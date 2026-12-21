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
    var compiledValidation: (name: String, model: CompilationIdentity)? { get }
    var publicActionChecks: [RenderedPublicActionCheck] { get }
    func initialEvaluationFailureBundle(capturingRecord: Bool) throws -> TLAModuleBundle?
    var checkNames: Set<String> { get }
    var invariantNames: Set<String> { get }
    var reachabilityNames: Set<String> { get }
    var temporalNames: Set<String> { get }
    var refinementNames: Set<String> { get }
    var checksDeadlock: Bool { get }
    var behavior: ModelBehavior { get }

    func tlaBundle(
        checking checks: Set<String>, checkDeadlock: Bool, symmetryReduction: SymmetryReduction, behavior: ModelBehavior?) throws -> TLAModuleBundle
    func temporalObligationBundles(checking name: String) throws -> [TLAModuleBundle]?
    func referenceChecks(_ names: Set<String>, checkDeadlock: Bool) throws -> (invariants: [String], properties: [String])
}

extension RenderedSpecification: GraphSpecification {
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
    let checksDeadlock: Bool
    let behavior: ModelBehavior
    let checkNames: Set<String>
    let compiledValidation: (name: String, model: CompilationIdentity)?
    let publicActionChecks: [RenderedPublicActionCheck] = []

    func initialEvaluationFailureBundle(capturingRecord: Bool) throws -> TLAModuleBundle? { nil }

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

    init<Scenario: ModelValidationScenario>(source: String, file: String, identity: CompilationIdentity, scenario: Scenario) throws {
        let names = Scenario.Machine.formalPropertyNames
        let selection = Set(scenario.checking.properties.compactMap { names[$0] })
        guard selection.count == scenario.checking.properties.count, scenario.formalPropertyNames == names,
              scenario.selectedSymmetry == nil, !scenario.usesView, scenario.selectedFairnessProfileName == nil,
              scenario.checking.globalFreeze == nil, try scenario.formalInteractions().isEmpty,
              try scenario.externalRunParameters()?.entries.isEmpty == true else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "unsupported comparison options")
        }
        try self.init(source: source, file: file, declaration: Scenario.modelDeclarationName,
            selection: selection, deadlock: scenario.checking.checkDeadlock, behavior: scenario.behavior,
            validation: (scenario.name, identity))
    }

    private init(source: String, file: String, declaration: String, selection: Set<String>? = nil, deadlock: Bool = true,
                 behavior: ModelBehavior = .specification, validation: (name: String, model: CompilationIdentity)? = nil) throws {
        let result = Gate.check(source: source, file: file)
        guard result.diagnostics.isEmpty else {
            throw EvidenceFormatError.invalidField(record: declaration, field: result.diagnostics.map(\.description).joined(separator: "\n"))
        }
        let matches = result.models.filter { $0.name.swift == declaration }
        guard matches.count == 1, let model = matches.first else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "expected one checked model")
        }
        guard model.settings.isEmpty, model.processes.isEmpty, model.fields.allSatisfy({ field in
            switch field.start {
            case .value(let value), .anyOf(let value): !value.canTrapItself && value.calledHelpers.isEmpty
            }
        }) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "unsupported comparison start")
        }
        let exported = try model.exported()
        let available = Set(exported.checks.claims.keys.map(\.text))
        let selected = selection ?? available
        guard selected.isSubset(of: available) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "unknown selected property")
        }
        compiledValidation = validation
        checkNames = selected
        checksDeadlock = deadlock
        self.behavior = behavior
        module = exported
        actions = try Self.actions(model, exported)
        tlaBundle = try exported.comparisonBundle(checking: Set(exported.checks.claims.keys.filter { selected.contains($0.text) }),
            checkDeadlock: deadlock, behavior: behavior == .specification ? .specification : .initialAndNext,
            identity: validation?.model)
    }

    private static func actions(_ model: Model, _ exported: ExportedModule) throws -> [RenderedAction] {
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
                    values = family.cases.map { item in
                        switch item.encoding {
                        case .modelValue: .constant(item.text)
                        case .string: .string(item.text)
                        case .integer(let value): .int(value)
                        }
                    }
                case (.members(let members), .int):
                    guard case .apply(.rangeMembers, let ranges) = members.kind,
                          case .apply(let op, let limits) = ranges[0].kind, op == .closedRange || op == .halfOpenRange,
                          case .int(let lower) = limits[0].kind, case .int(let upper) = limits[1].kind,
                          lower <= upper, lower >= Int32.min, upper <= Int32.max else {
                        throw EvidenceFormatError.invalidField(record: name, field: "finite integer action domain")
                    }
                    values = (lower..<(op == .closedRange ? upper + 1 : upper)).map(TLAValue.int)
                default: throw EvidenceFormatError.invalidField(record: name, field: "finite action domain")
                }
                calls = calls.flatMap { arguments in values.map { arguments + [$0] } }
            }
            return calls.map { arguments in
                let invocation = FormalActionCall(name: name, arguments: arguments)
                return RenderedAction(sourceName: name, arguments: arguments, renderedName: invocation.description)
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
            guard limit > 0, module.checks.symmetries.count == 1 else {
                throw EvidenceFormatError.invalidField(record: module.identifiers.module.text, field: "symmetry reduction")
            }
            symmetry = module.checks.symmetries.first
        }
        return try module.comparisonBundle(checking: Set(module.checks.claims.keys.filter { checks.contains($0.text) }),
            checkDeadlock: checkDeadlock, behavior: (behavior ?? self.behavior) == .specification ? .specification : .initialAndNext,
            symmetry: symmetry, identity: compiledValidation?.model)
    }

    func referenceChecks(_ names: Set<String>, checkDeadlock: Bool) throws -> (invariants: [String], properties: [String]) {
        guard names.isSubset(of: checkNames) else {
            throw EvidenceFormatError.invalidField(record: module.identifiers.module.text, field: "reference check selection")
        }
        let safety = names.intersection(invariantNames.union(reachabilityNames))
        return (safety.sorted(), names.subtracting(safety).sorted())
    }

    /// The export defines one operator per temporal claim, including its quantifiers.
    func temporalObligationBundles(checking name: String) throws -> [TLAModuleBundle]? { nil }
}
