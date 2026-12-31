import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore

package typealias CheckedModel = SwiftTLACheckedModel.Model

/// What a graph comparison uses from its TLA+ input. The native graph and
/// observed property results are computed independently of this description.
package protocol GraphSpecification: Sendable {
    var tlaBundle: TLAModuleBundle { get }
    var actions: [RenderedAction] { get }
    var positionProjection: PositionProjection? { get }
    var projectionStartFailure: InitialEvaluationFailure? { get }
    var compiledValidation: (name: String, model: CompilationIdentity)? { get }
    var publicActionChecks: [RenderedPublicActionCheck] { get }
    func initialEvaluationFailureBundle(capturingRecord: Bool) throws -> TLAModuleBundle?
    var checkNames: Set<String> { get }
    var invariantNames: Set<String> { get }
    var reachabilityNames: Set<String> { get }
    var temporalNames: Set<String> { get }
    var refinementNames: Set<String> { get }
    /// The invariant named in a TLC violation. A reachability probe tests the negated goal.
    func violationOperator(for name: String) -> String
    var checksDeadlock: Bool { get }
    var isAssumptionsOnly: Bool { get }
    var behavior: ModelBehavior { get }

    func tlaBundle(
        checking checks: Set<String>, checkDeadlock: Bool, symmetryReduction: SymmetryReduction, behavior: ModelBehavior?) throws -> TLAModuleBundle
    func temporalObligationBundles(checking name: String) throws -> [TLAModuleBundle]?
    func referenceChecks(_ names: Set<String>, checkDeadlock: Bool) throws -> (invariants: [String], properties: [String])
}

extension GraphSpecification {
    package var projectionStartFailure: InitialEvaluationFailure? { nil }

    /// Recompute the checked source and configuration identity without creating a graph.
    func startupIdentity() throws -> String {
        guard let model = compiledValidation?.model.value, let probe = try initialEvaluationFailureBundle() else {
            throw ValidationEvidenceComparisonError.invalidEvidence("unmapped initial failure source")
        }
        let identity: [String: Any] = ["compiled": model, "configuration": probe.cfg, "inputs": bundleInputJSON(probe)]
        return SHA256.hex(try JSONSerialization.data(withJSONObject: identity, options: [.sortedKeys]))
    }

    package func initialEvaluationFailureBundle() throws -> TLAModuleBundle? {
        try initialEvaluationFailureBundle(capturingRecord: true) ?? initialEvaluationFailureBundle(capturingRecord: false)
    }

    package func tlaBundle(
        checking checks: Set<String>, checkDeadlock: Bool, symmetryReduction: SymmetryReduction = .disabled) throws -> TLAModuleBundle {
        try tlaBundle(checking: checks, checkDeadlock: checkDeadlock, symmetryReduction: symmetryReduction, behavior: nil)
    }

    package func tlaBundle(symmetryReduction: SymmetryReduction) throws -> TLAModuleBundle {
        try tlaBundle(checking: checkNames, checkDeadlock: checksDeadlock, symmetryReduction: symmetryReduction)
    }
}

extension SystemMemberMachine {
    static var declaration: (name: String, digest: String)? {
        (SystemModel.self as? any CheckableModel.Type)?._swiftTLADeclaration
    }
}

/// Read the authored declarations, including their domains and formal names, independently of the native machine.
struct CheckedGraphSpecification: GraphSpecification {
    private let module: ExportedModule
    private let assertions: [String: TLAName]
    let tlaBundle: TLAModuleBundle
    let actions: [RenderedAction]
    let positionProjection: PositionProjection?
    let linkedProjection: LinkedProjection?
    let projectionStartFailure: InitialEvaluationFailure?
    let checksDeadlock: Bool
    var isAssumptionsOnly: Bool { module.checks.assumptionsOnly }
    let behavior: ModelBehavior
    let symmetry: TLAName?
    let view: TLAName?
    let profile: TLAName?
    let checkNames: Set<String>
    let compiledValidation: (name: String, model: CompilationIdentity)?
    let publicActionChecks: [RenderedPublicActionCheck]

    func initialEvaluationFailureBundle(capturingRecord: Bool) throws -> TLAModuleBundle? {
        guard let probe = module.initialProbe(capturingEvents: capturingRecord) else { return nil }
        return try tlaBundle.withProbe(.init(name: probe.name, tla: probe.tla, cfg: probe.configuration))
    }

    func violationOperator(for name: String) -> String {
        if let key = TLAName(name), case .reachable(let probe) = module.checks.claims[key] { return probe.text }
        return assertions[name]?.text ?? name
    }

    var invariantNames: Set<String> {
        names { $0 == .invariant }.union(checkNames.intersection(assertions.keys))
    }
    var reachabilityNames: Set<String> { names { if case .reachable = $0 { return true }; return false } }
    var temporalNames: Set<String> { names { $0 == .temporal } }
    var refinementNames: Set<String> { names { if case .refinement = $0 { return true }; return false } }

    private func names(_ include: (ExportedConfiguration.Claim) -> Bool) -> Set<String> {
        Set(module.checks.claims.compactMap { include($0.value) ? $0.key.text : nil }).intersection(checkNames)
    }

    init(file: String, declaration: String) throws {
        let source = try String(contentsOfFile: file, encoding: .utf8)
        try self.init(source: source, file: file, declaration: declaration)
    }

    init<Scenario: ModelValidationScenario>(result: Gate.Result, identity: CompilationIdentity, scenario: Scenario,
                                            captureFailures: Bool = true) throws {
        var name = Scenario.modelDeclarationName
        if result.diagnostics.isEmpty, let machine = Scenario.Machine.self as? any SystemMemberMachine.Type,
            let expected = machine.declaration {
            // A standalone declaration slice has no owner. In a file with owners the full path must agree.
            let records = result.declarations.map(\.record)
            let slice = records.count == 1 && records.first?.name == name && expected.name.split(separator: ".").last.map(String.init) == name
            if !slice { name = expected.name }
            guard records.contains(where: { $0.name == name && $0.digest == expected.digest }) else {
                throw EvidenceFormatError.invalidField(record: scenario.name, field: "model declaration " + expected.name)
            }
        }
        try self.init(checked: Self.select(result, name), declaration: name,
                      identity: identity, scenario: scenario, captureFailures: captureFailures)
    }

    init<Scenario: ModelValidationScenario>(checked: CheckedModel, declaration name: String, identity: CompilationIdentity,
                                            scenario: Scenario, captureFailures: Bool = true) throws {
        let names = Scenario.Machine.formalPropertyNames
        let selection = Set(scenario.checking.properties.compactMap { names[$0] })
        guard selection.count == scenario.checking.properties.count, scenario.formalPropertyNames == names,
              scenario.usesView == (scenario.selectedViewName != nil),
              let settings = try scenario.externalRunParameters() else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "unsupported comparison options")
        }
        if case .simulation = scenario.checkingMode, scenario.checking.globalFreeze != nil {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "global freeze requires breadth-first search")
        }
        guard identity.value == scenario.compilationIdentity else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "compiled validation identity")
        }
        try self.init(checked: checked, declaration: name,
            selection: selection, deadlock: scenario.checking.checkDeadlock, behavior: scenario.behavior,
            validation: (scenario.name, identity), settings: settings, nativeStart: {
                guard let first = try scenario.initialMachines().first else { return nil }
                return try first.exportedProjection(of: first.snapshot)
            },
            interactions: scenario.formalInteractions(), symmetry: scenario.selectedSymmetry, view: scenario.selectedViewName,
            profile: scenario.selectedFairnessProfileName, freeze: scenario.checking.globalFreeze, captureFailures: captureFailures)
        guard scenario.selectedViewOperator == view?.text else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "selected state view operator")
        }
    }

    init(result: Gate.Result, identity: CompilationIdentity, assumptions: any AssumptionValidationScenario) throws {
        try self.init(checked: Self.select(result, assumptions.modelDeclarationName), identity: identity, assumptions: assumptions)
    }

    init(checked: CheckedModel, identity: CompilationIdentity, assumptions: any AssumptionValidationScenario) throws {
        try self.init(checked: checked, declaration: assumptions.modelDeclarationName,
            selection: [], deadlock: false, validation: (assumptions.name, identity), settings: assumptions.formalParameters())
        guard isAssumptionsOnly else { throw AssumptionValidationError.invalidScenario(assumptions.name) }
    }

    init(source: String, file: String, declaration: String, symmetry: String? = nil, view: String? = nil, profile: String? = nil) throws {
        try self.init(result: Gate.check(source: source, file: file), declaration: declaration, symmetry: symmetry, view: view, profile: profile)
    }

    private static func select(_ result: Gate.Result, _ declaration: String) throws -> CheckedModel {
        guard result.diagnostics.isEmpty else {
            throw EvidenceFormatError.invalidField(record: declaration, field: result.diagnostics.map(\.description).joined(separator: "\n"))
        }
        let matches = result.declarations.filter { $0.record.name == declaration }.map(\.model)
        guard matches.count == 1, let checked = matches.first else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "expected one checked model")
        }
        return checked
    }

    init(
         result: Gate.Result, declaration: String, selection: Set<String>? = nil, deadlock: Bool = true,
         behavior: ModelBehavior = .specification, validation: (name: String, model: CompilationIdentity)? = nil,
         settings: TLAStateProjection? = nil, nativeStart: (() throws -> TLAStateProjection?)? = nil,
         interactions: [FormalPublicActionContract] = [],
         symmetry: String? = nil, view: String? = nil, profile: String? = nil, freeze: GlobalFreeze? = nil,
         captureFailures: Bool = true) throws {
        try self.init(checked: Self.select(result, declaration), declaration: declaration, selection: selection, deadlock: deadlock,
                      behavior: behavior, validation: validation, settings: settings, nativeStart: nativeStart, interactions: interactions,
                      symmetry: symmetry, view: view, profile: profile, freeze: freeze, captureFailures: captureFailures)
    }

    private init(
         checked: CheckedModel, declaration: String, selection: Set<String>? = nil, deadlock: Bool = true,
         behavior: ModelBehavior = .specification, validation: (name: String, model: CompilationIdentity)? = nil,
         settings: TLAStateProjection? = nil, nativeStart: (() throws -> TLAStateProjection?)? = nil,
         interactions: [FormalPublicActionContract] = [],
         symmetry: String? = nil, view: String? = nil, profile: String? = nil, freeze: GlobalFreeze? = nil,
         captureFailures: Bool = true) throws {
        let model = try settings.map { try checked.configured(with: $0) } ?? checked
        guard !model.hasUnboundedInitialDomain else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "TLC cannot enumerate an unbounded initial domain")
        }
        guard model.settings.allSatisfy({ $0.value != nil }) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "unsupported comparison start")
        }
        let exported: ExportedModule
        if captureFailures {
            exported = try model.exportedForComparison(freezing: freeze.map { policy in
                (policy.fields.map { ($0.sourceName, $0.formalName) }, policy.goal)
            }, temporalBindings: model.temporalBindings(), keyClasses: model.keyClasses(in: settings))
        } else {
            // Compare the shipped module itself. Diagnostic export records every failing branch
            // separately, which prevents sharing the continuation after a conditional.
            guard freeze == nil, try model.temporalBindings().isEmpty, model.keyClasses(in: settings).isEmpty else {
                throw EvidenceFormatError.invalidField(record: declaration, field: "requires a specialized comparison export")
            }
            exported = try model.exported()
        }
        assertions = try model.assertionOperators(in: exported, captureFailures: captureFailures)
        let available = Set(exported.checks.claims.keys.map(\.text)).union(assertions.keys)
        let selected = selection ?? available
        guard selected.isSubset(of: available) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "unknown selected property")
        }
        // CheckRequest stores a prefixed symmetry operator, a Swift view name and
        // a formal fairness name. Resolve each against the same declarations as Export.
        let requestedSymmetry = try symmetry.map { requested in
            guard let name = exported.checks.symmetries.first(where: { "Symm" + $0.text == requested }) else {
                throw EvidenceFormatError.invalidField(record: declaration, field: "selected symmetry")
            }
            return name
        }
        // A temporal check needs the unreduced graph, even if a run over the
        // same configuration can derive a symmetry for safety checks.
        let liveness = exported.checks.claims.contains { name, claim in
            guard selected.contains(name.text) else { return false }
            switch claim {
            case .temporal, .refinement: return true
            default: return false
            }
        }
        self.symmetry = requestedSymmetry ?? (liveness ? nil : exported.checks.derivedSymmetry)
        self.view = try view.map { requested in
            guard let helper = model.helpers.first(where: { $0.isStateView && $0.name.swift == requested }),
                  let name = TLAName(helper.name.tla ?? helper.name.swift) else {
                throw EvidenceFormatError.invalidField(record: declaration, field: "selected state view")
            }
            return name
        }
        self.profile = try profile.map { requested in
            guard let name = exported.checks.profiles.first(where: { $0.text == requested }) else {
                throw EvidenceFormatError.invalidField(record: declaration, field: "selected fairness profile")
            }
            return name
        }
        compiledValidation = validation
        checkNames = selected
        checksDeadlock = deadlock
        self.behavior = behavior
        module = exported
        let linked = try LinkedProjection(model: model, names: exported.identifiers)
        linkedProjection = linked
        // Process projection may already have requested a start. Preserve its terminal
        // error so validation cannot repeat a failing initializer to recover evidence.
        do {
            let position = try PositionProjection(model: model, names: exported.identifiers, nativeStart: {
                guard let start = try nativeStart?() else { return nil }
                return try linked?.state(start) ?? start
            })
            positionProjection = position
            projectionStartFailure = nil
        } catch let failure as InitialEvaluationFailure {
            positionProjection = nil
            projectionStartFailure = failure
        }
        var labels = try Self.actions(model, exported)
        let heldPosition = model.processes.contains { !$0.path.isEmpty }
        if heldPosition || positionProjection?.storesPosition == true, let end = exported.identifiers.terminating {
            labels.append(RenderedAction(sourceName: end.text, arguments: [], renderedName: end.text))
        }
        actions = labels
        tlaBundle = try exported.comparisonBundle(checking: Set(exported.checks.claims.keys.filter { selected.contains($0.text) }),
            checkDeadlock: deadlock, behavior: behavior == .specification ? .specification : .initialAndNext,
            symmetry: self.symmetry, view: self.view, profile: self.profile, identity: validation?.model)
        publicActionChecks = try Self.publicActions(interactions, model: model, exported: exported, actions: actions,
            position: positionProjection, bundle: tlaBundle)
    }

    private static func actions(_ model: CheckedModel, _ exported: ExportedModule) throws -> [RenderedAction] {
        // A procedure's source label belongs to its turn, even for a family
        // or a comparison that does not need a native snapshot.
        var procedures: [Int: String] = [:]
        for process in model.processes {
            guard let plan = process.plan else { continue }
            for (step, turn) in zip(process.steps, plan.turns) {
                if let frame = turn.frame { procedures[step] = "procedure.\(frame.procedure).\(turn.sourceLabel)" }
            }
        }
        return try model.actions.enumerated().flatMap { index, action -> [RenderedAction] in
            let name = action.name.tla ?? action.name.swift
            let key = exported.identifiers.orderedActions[index]
            guard exported.identifiers.actions[key] == action.name.swift else {
                throw EvidenceFormatError.invalidField(record: action.name.swift, field: "exported action")
            }
            var calls: [[TLAValue]] = [[]]
            for parameter in action.parameters {
                calls = try calls.flatMap { arguments in
                    try model.actionValues(parameter, after: arguments).map { arguments + [$0] }
                }
            }
            return calls.map { arguments in
                let invocation = FormalActionCall(name: key.text, arguments: arguments)
                return RenderedAction(sourceName: procedures[index] ?? name, emittedBaseName: key.text,
                    arguments: arguments, renderedName: invocation.description,
                    replyWitness: exported.identifiers.replyWitnesses[key]?.text)
            }
        }
    }

    func tlaBundle(
        checking checks: Set<String>, checkDeadlock: Bool, symmetryReduction: SymmetryReduction, behavior: ModelBehavior?) throws -> TLAModuleBundle {
        guard checks.isSubset(of: checkNames) else {
            throw EvidenceFormatError.invalidField(record: module.identifiers.module.text, field: "unknown selected property")
        }
        var symmetry: TLAName?
        if case .enabled(let limit) = symmetryReduction {
            guard limit > 0, self.symmetry != nil || module.checks.symmetries.count == 1 else {
                throw EvidenceFormatError.invalidField(record: module.identifiers.module.text, field: "symmetry reduction")
            }
            symmetry = self.symmetry ?? module.checks.symmetries.first
        }
        return try module.comparisonBundle(checking: Set(module.checks.claims.keys.filter { checks.contains($0.text) }),
            checkDeadlock: checkDeadlock, behavior: (behavior ?? self.behavior) == .specification ? .specification : .initialAndNext,
            symmetry: symmetry, view: view, profile: (behavior ?? self.behavior) == .specification ? profile : nil,
            identity: compiledValidation?.model)
    }

    func referenceChecks(_ names: Set<String>, checkDeadlock: Bool) throws -> (invariants: [String], properties: [String]) {
        guard names.isSubset(of: checkNames) else {
            throw EvidenceFormatError.invalidField(record: module.identifiers.module.text, field: "reference check selection")
        }
        let safety = names.intersection(invariantNames.union(reachabilityNames))
        return (safety.sorted(), names.subtracting(safety).sorted())
    }

    func temporalObligationBundles(checking name: String) throws -> [TLAModuleBundle]? {
        guard checkNames.contains(name), let key = TLAName(name) else {
            throw EvidenceFormatError.invalidField(record: name, field: "unselected temporal property")
        }
        let start: ExportedConfiguration.Behavior = behavior == .specification ? .specification : .initialAndNext
        return module.checks.partitions(for: key, behavior: start, view: view, profile: profile)?.map {
            tlaBundle.replacingConfiguration($0)
        }
    }
}
