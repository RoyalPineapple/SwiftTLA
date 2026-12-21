import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompiler
import SwiftTLAExport
import SwiftTLAGateCore

/// What a graph comparison uses from its TLA+ input. The native graph and
/// observed property results are computed independently of this description.
package protocol GraphSpecification: Sendable {
    var tlaBundle: TLAModuleBundle { get }
    var actions: [RenderedAction] { get }
    var positionProjection: PositionProjection? { get }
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

extension RenderedSpecification: GraphSpecification {
    package var positionProjection: PositionProjection? { nil }
    package var publicActionChecks: [RenderedPublicActionCheck] { [] }
    package func violationOperator(for name: String) -> String { name }

    package func referenceChecks(_ names: Set<String>, checkDeadlock: Bool) throws -> (invariants: [String], properties: [String]) {
        let selection = try checkSelection(checking: names, checkDeadlock: checkDeadlock)
        return (selection.tlcInvariantNames, selection.tlcPropertyNames)
    }
}

extension GraphSpecification {
    package func initialEvaluationFailureBundle() throws -> TLAModuleBundle? {
        try initialEvaluationFailureBundle(capturingRecord: false)
    }

    package func tlaBundle(
        checking checks: Set<String>, checkDeadlock: Bool, symmetryReduction: SymmetryReduction = .disabled) throws -> TLAModuleBundle {
        try tlaBundle(checking: checks, checkDeadlock: checkDeadlock, symmetryReduction: symmetryReduction, behavior: nil)
    }

    package func tlaBundle(symmetryReduction: SymmetryReduction) throws -> TLAModuleBundle {
        try tlaBundle(checking: checkNames, checkDeadlock: checksDeadlock, symmetryReduction: symmetryReduction)
    }
}

/// Read the authored declarations, including their domains and formal names, independently of the native machine.
struct CheckedGraphSpecification: GraphSpecification {
    private let module: ExportedModule
    let tlaBundle: TLAModuleBundle
    let actions: [RenderedAction]
    let positionProjection: PositionProjection?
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
        guard !capturingRecord, let probe = module.initialProbe else { return nil }
        return try tlaBundle.withProbe(.init(name: probe.name, tla: probe.tla, cfg: probe.configuration))
    }

    func violationOperator(for name: String) -> String {
        if let key = TLAName(name), case .reachable(let probe) = module.checks.claims[key] { return probe.text }
        return name
    }

    var invariantNames: Set<String> { names { $0 == .invariant } }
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

    init<Scenario: ModelValidationScenario>(result: Gate.Result, identity: CompilationIdentity, scenario: Scenario) throws {
        let names = Scenario.Machine.formalPropertyNames
        let selection = Set(scenario.checking.properties.compactMap { names[$0] })
        guard selection.count == scenario.checking.properties.count, scenario.formalPropertyNames == names,
              scenario.usesView == (scenario.selectedViewName != nil),
              scenario.checking.globalFreeze == nil,
              let settings = try scenario.externalRunParameters() else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "unsupported comparison options")
        }
        try self.init(result: result, declaration: Scenario.modelDeclarationName,
            selection: selection, deadlock: scenario.checking.checkDeadlock, behavior: scenario.behavior,
            validation: (scenario.name, identity), settings: settings, nativeStart: {
                guard let first = try scenario.initialOutcomes().states.first else { return nil }
                return try first.formalProjection(of: first.snapshot)
            },
            interactions: scenario.formalInteractions(), symmetry: scenario.selectedSymmetry, view: scenario.selectedViewName,
            profile: scenario.selectedFairnessProfileName)
    }

    init(result: Gate.Result, identity: CompilationIdentity, assumptions: any AssumptionValidationScenario) throws {
        try self.init(result: result, declaration: assumptions.modelDeclarationName,
            selection: [], deadlock: false, validation: (assumptions.name, identity), settings: assumptions.formalParameters())
        guard isAssumptionsOnly else { throw AssumptionValidationError.invalidScenario(assumptions.name) }
    }

    init(source: String, file: String, declaration: String, symmetry: String? = nil, view: String? = nil, profile: String? = nil) throws {
        try self.init(result: Gate.check(source: source, file: file), declaration: declaration, symmetry: symmetry, view: view, profile: profile)
    }

    init(
         result: Gate.Result, declaration: String, selection: Set<String>? = nil, deadlock: Bool = true,
         behavior: ModelBehavior = .specification, validation: (name: String, model: CompilationIdentity)? = nil,
         settings: TLAStateProjection? = nil, nativeStart: (() throws -> TLAStateProjection?)? = nil,
         interactions: [FormalPublicActionContract] = [],
         symmetry: String? = nil, view: String? = nil, profile: String? = nil) throws {
        guard result.diagnostics.isEmpty else {
            throw EvidenceFormatError.invalidField(record: declaration, field: result.diagnostics.map(\.description).joined(separator: "\n"))
        }
        let matches = result.declarations.filter { $0.record.name == declaration }.map(\.model)
        guard matches.count == 1, let checked = matches.first else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "expected one checked model")
        }
        let model = try settings.map { try checked.configured(with: $0) } ?? checked
        guard !model.hasUnboundedInitialDomain else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "TLC cannot enumerate an unbounded initial domain")
        }
        guard model.settings.allSatisfy({ $0.value != nil }) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "unsupported comparison start")
        }
        let exported = try model.exportedForComparison()
        let available = Set(exported.checks.claims.keys.map(\.text))
        let selected = selection ?? available
        guard selected.isSubset(of: available) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "unknown selected property")
        }
        // CheckRequest stores a prefixed symmetry operator, a Swift view name and
        // a formal fairness name. Resolve each against the same declarations as Export.
        self.symmetry = try symmetry.map { requested in
            guard let name = exported.checks.symmetries.first(where: { "Symm" + $0.text == requested }) else {
                throw EvidenceFormatError.invalidField(record: declaration, field: "selected symmetry")
            }
            return name
        }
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
        positionProjection = try PositionProjection(model: model, names: exported.identifiers, nativeStart: nativeStart)
        var labels = try Self.actions(model, exported, settings: settings, procedure: positionProjection?.procedure)
        if positionProjection?.native != nil, let end = exported.identifiers.terminating {
            labels.append(RenderedAction(sourceName: end.text, arguments: [], renderedName: end.text))
        }
        actions = labels
        tlaBundle = try exported.comparisonBundle(checking: Set(exported.checks.claims.keys.filter { selected.contains($0.text) }),
            checkDeadlock: deadlock, behavior: behavior == .specification ? .specification : .initialAndNext,
            symmetry: self.symmetry, view: self.view, profile: self.profile, identity: validation?.model)
        publicActionChecks = try Self.publicActions(interactions, model: model, exported: exported, actions: actions,
            position: positionProjection, bundle: tlaBundle)
    }

    private static func actions(
        _ model: Model, _ exported: ExportedModule, settings: TLAStateProjection?, procedure: ProcedureProjection?
    ) throws -> [RenderedAction] {
        try model.actions.flatMap { action -> [RenderedAction] in
            let name = action.name.tla ?? action.name.swift
            guard let key = TLAName(name), exported.identifiers.actions[key] == action.name.swift else {
                throw EvidenceFormatError.invalidField(record: action.name.swift, field: "exported action")
            }
            var calls: [[TLAValue]] = [[]]
            for parameter in action.parameters {
                let values: [TLAValue]
                switch (parameter.domain, parameter.type) {
                case (.wholeType, .bool): values = [.bool(false), .bool(true)]
                case (.wholeType, .enumeration(let family)) where !family.tagged && !family.isUnion:
                    values = family.cases.map(\.formalValue)
                case (.members(let members), _):
                    switch members.kind {
                    case .setLiteral(let members):
                        values = try Set(members.map { item -> TLAValue in
                            switch item.kind {
                            case .int(let n): return .int(n)
                            case .bool(let b): return .bool(b)
                            case .string(let s): return .string(s)
                            case .enumCase(let index, _) where item.isWrittenOut:
                                if case .enumeration(let family) = item.type { return family.cases[index].formalValue }
                                fallthrough
                            default: throw EvidenceFormatError.invalidField(record: name, field: "literal action domain")
                            }
                        }).sorted()
                    case .setting(let id):
                        let setting = model.settings[id.index]
                        guard let key = TLAStateProjection.Token(validating: setting.name.swift),
                              case .set(let domain) = settings?.value(for: key) else {
                            throw EvidenceFormatError.invalidField(record: name, field: "configured action domain")
                        }
                        values = domain.sorted()
                    case .apply(.rangeMembers, let ranges):
                        guard case .apply(let op, let limits) = ranges[0].kind, op == .closedRange || op == .halfOpenRange,
                              case .int(let lower) = limits[0].kind, case .int(let upper) = limits[1].kind,
                              lower <= upper, lower >= Int32.min, upper <= Int32.max else {
                            throw EvidenceFormatError.invalidField(record: name, field: "finite integer action domain")
                        }
                        values = (lower..<(op == .closedRange ? upper + 1 : upper)).map(TLAValue.int)
                    default: throw EvidenceFormatError.invalidField(record: name, field: "finite action domain")
                    }
                default: throw EvidenceFormatError.invalidField(record: name, field: "finite action domain")
                }
                calls = calls.flatMap { arguments in values.map { arguments + [$0] } }
            }
            return calls.map { arguments in
                let invocation = FormalActionCall(name: name, arguments: arguments)
                return RenderedAction(sourceName: procedure?.actions[name] ?? name, emittedBaseName: name,
                    arguments: arguments, renderedName: invocation.description)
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
