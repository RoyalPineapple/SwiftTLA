import Crypto
import Foundation
import enum SwiftTLAGateCore.Gate
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import typealias SwiftTLACheckedModel.FieldID
import struct SwiftTLACheckedModel.Model
import enum SwiftTLACheckedModel.ModelType
import struct SwiftTLACheckedModel.Name
import struct SwiftTLACheckedModel.SourceSpan
import struct SwiftTLAExport.FormalNames

/// What the generated Swift takes from the model's Swift source beyond its compiled program: Swift spellings and
/// storage choices, the registered header and the diagnostic locations.
///
/// It is computed in one place (`ModelSourceCompiler.surface`) from the author's syntax and the gate's checked result;
/// nothing is read from syntax after that.
package struct GeneratedSurface: Sendable {
    package var typeName: String
    /// The gate's checked model of the declaration (`Gate.DeclarationResult.model`). The machine takes its fields, settings
    /// and their types from here. For the own part of a model with members it is the whole model's.
    package var checked: SwiftTLACheckedModel.Model?
    package var implementationDependencies: [String: String]?
    /// The model is an enum namespace whose generated machine is the nested `Machine`.
    package var namespace = false
    /// One case per formal action. Keep the Swift identifier exactly as declared,
    /// including any backticks needed when the generated machine references it.
    package struct ActionCase: Sendable, Equatable {
        package let identifier: String
        package let labels: [String]
        package var name: String { Name.unescaped(identifier) }
    }
    package var actionCases: [String: ActionCase] = [:]
    package var constrainedConfigurationFields: Set<String> = []
    /// The author's Swift type of each configuration field, by field name.
    package var authoredConfigurationTypes: [String: AuthoredSwiftType] = [:]
    package var sourceSetIdentities: Set<String> = []
    /// Visible model declarations that share a name with an emitted Swift collection type or constructor.
    var shadowedSwiftCollections: Set<String> = []
    /// The shared declarations (`@TLAShared`) of linked modules the model names. Each is a top-level Swift type.
    package var sharedTypeNames: Set<String> = []
    /// The Swift spelling to use from generated scopes, alongside each record's declared field types.
    var authoredRecords: [CompiledValueType: (swiftName: String, fields: [String: AuthoredSwiftType])] = [:]
    package var isParameterlessRefinementTarget = false
    /// A separately emitted operation has to call through the declaring type for private access.
    package var targetBinding = false
    package var emitsValueStep = false
    /// The source location of each choice arm, keyed by the arm's ordinal among the model's arms.
    package var branchLocations: [Int: String] = [:]
    /// The source location of each assertion's call, its opening parenthesis, as the model's `assert` reports it.
    package var assertionLocations: [SourceSpan: String] = [:]
    /// The assertions each action reaches, by the action's Swift name, in the order its body reaches them (an
    /// inlined helper's at each call). The check runs the author's method to test one of them.
    package var actionAssertions: [String: [SourceSpan]] = [:]
    /// The Swift method of each action or process turn.
    package var actionLocations: [String: String] = [:]
    /// The authored location of each invariant, keyed by the source property name.
    package var invariantLocations: [String: String] = [:]
    /// The `@TLAName(label:)` of each claim and refinement that has one, by the name the author declared.
    package var claimDisplayLabels: [String: String] = [:]
    /// The author's property behind each refinement, by the refinement's formal name. The generated check calls it.
    package var refinementGetters: [String: String] = [:]
    package var effectsType: String?
    package var authoredHeader: SpecTypeHeader?
    /// The checked operations belong to the value that holds the children.
    package var isOwnPart = false
    /// The own part's `@Owned` members, by property name. Its machine's state does not hold them, so a step it takes
    /// on the struct keeps them as they were (`SwiftEmitter.heldSource`).
    package var ownedMembers: [String] = []
    /// The steps that access a member and whether the whole holder supplies a state key for stutter checks.
    package var memberSteps: Set<String> = []
    /// Own actions whose bodies are absent from this view because they use owned members.
    package var memberActions: Set<String> = []
    /// The author's struct, when the model is one: what the generated machine needs to build it and call its methods.
    package var authoredStruct: AuthoredStruct?

    /// A fairness rule that counts only the steps that change `on` or keep `preserving`, members of the author's struct
    /// read on the states before and after a step. `action` is the Swift name of the rule's action, `nil` for `.next`.
    package struct FairnessProjection: Sendable {
        package let action: String?
        package let strong: Bool
        package let on: String?
        package let preserving: String?
    }

    package struct AuthoredStruct: Sendable {
        package var reads = Gate.EnabledReads()
        package enum Domain: Sendable {
            case authored(String)
            case copyID(String)
        }

        package struct Method: Sendable {
            /// The argument label of each parameter, `nil` for `_`.
            package var labels: [String?]
            /// Keep the local Swift name for diagnostics when the parameter shadows a stored field.
            /// Implicit finite types have no explicit domain. Copy IDs use the check's bound by type.
            package var domains: [(parameter: String, domain: Domain?)] = []
            /// The parameters without `@In` that take what the model's holder sends: none is tried alone, and the holder's
            /// value is never refused for not being one.
            package var sentByHolder: Set<Int> = []
            package var resultType: String?
            package var presentType: String?
            /// The Swift type the author wrote for each parameter, in order: the payload of its `Action` case.
            package var parameterTypes: [String] = []
            /// The checked type of each parameter, in order.
            package var parameterModelTypes: [ModelType] = []
        }

        /// Actions and turns that can refuse only before their first write and never make a choice.
        /// A run to completion can take them on the state it holds, in place.
        package var inPlaceSteps: Set<String> = []
        /// Actions that make a choice and otherwise run in place (`Gate.DeclarationResult.pickingSteps`): a running
        /// model takes one in place, trying the next value when a run is refused.
        package var pickingSteps: Set<String> = []
        /// Includes actions that require an isolated candidate for each attempt.
        package var choosingInputs: Set<String> = []
        /// Each parameter that takes what the model's holder sends, as "`action`'s `parameter`", in declaration order.
        /// The model has no check of its own, and its machine takes no such action from outside a holder.
        package var sentByHolder: [String] = []
        /// Methods that change no field and say nothing (`Gate.DeclarationResult.stillSteps`): a turn of one that leaves
        /// its process where it stood is no step.
        package var stillSteps: Set<String> = []
        /// Methods that can refuse (`Gate.DeclarationResult.refusingSteps`): a `#when` beyond the turn's own position
        /// test, a choice, a send, a request or a member's step. Only a turn of one is tried on a copy before its holder
        /// runs it.
        package var refusingSteps: Set<String> = []
        /// For each method that says nothing and writes only stored fields, the fields it may write
        /// (`Gate.DeclarationResult.writtenFields`), by name.
        package var writtenFields: [String: Set<String>] = [:]

        /// The empty value, `[]` or `[:]`, of each stored state property declared with an array, set or dictionary type,
        /// by name. A run to completion leaves it in the machine's own state while the author's struct it holds changes
        /// the collection, so that the struct is the buffer's only holder.
        package var emptyValues: [String: String] = [:]
        /// Parameter labels of the checked author initializer, and the order Swift consumes its choices.
        package var startParameters: [String] = []
        package var startChoices: [String] = []
        /// The struct declares `static var initial: State`, the preferred start for `init(configuredWith:)`.
        package var hasPreferredStart = false
        /// The struct has generic parameters, where Swift allows no static stored property.
        package var isGeneric = false
        var turnIdentity: String?
        /// The `@Action` methods by Swift name.
        package var actions: [String: Method]
        /// The generated method returning the domain of a process family.
        static let processDomainFunctionName = "_swiftTLAProcessDomain"
        /// The process functions in reading order and the continuations the parser resolved for both backends.
        package var processes: [SwiftTLACheckedModel.Model.Process] = []
        /// The type annotation of each stored state property that has one, by name, as the author wrote it.
        package var stateTypes: [String: String] = [:]
        /// The member type each process family's function takes, as the author wrote it; `nil` for a single process.
        package var processFamilyTypes: [String?] = []
        /// The receiver type supplies both the Swift reply case and its formal operation name.
        var linkedReplies: [String: (receiver: String, method: String)] = [:]
        /// One getter serves both the checker and any visible value queries. A
        /// missing input set means the declaration needs a sibling to resolve it.
        struct Claim: Sendable {
            let getter: String
            let enabledInputs: Set<String>?
            let query: Query?
        }
        var invariants: [String: Claim] = [:]
        var reachable: [String: Claim] = [:]
        /// The Swift name of each `@Invariant`, `@Reachable`, `@Eventually` and `@Temporal` claim, by formal name, whether or not the
        /// machine reads the claim from the struct. `#check` selects claims and names them in its report by it.
        package var claimSwiftNames: [String: String] = [:]
        /// The argument label of each parameter of each `@Temporal` method, `nil` for `_`, by formal name. A `@Temporal`
        /// property has no entry.
        /// Bound two-endpoint readers for declarations containing a selected step.
        package var temporalMoves: [String: String] = [:]
        package var temporalLabels: [String: [String?]] = [:]
        /// For each claim made once per value, by formal name: the method of the author's struct that gives the values of
        /// each parameter (`StructModelSyntax.domainFunctions`), or `nil` for a parameter whose values are every value of
        /// its type.
        package var temporalDomains: [String: [String?]] = [:]
        /// The claims marked with a temporal word, by formal name. The property is the formula's Bool leaf: the machine
        /// reads it as `.eventually(p)`, `.alwaysEventually(p)`, `.eventuallyAlways(p)` or `.leadsTo(source, p)`.
        package var temporalMarks: [String: TemporalMark] = [:]
        /// The `@Invariant` properties that read `previous`, by formal name: claims about moves.
        package var moveClaims: Set<String> = []
        package struct TemporalMark {
            /// The `TemporalCondition` case that wraps the leaf.
            let word: String
            /// The Swift name of the `@LeadsTo` start property.
            let source: String?
            /// Whether the property gives one Bool per id, which the machine reads for each id: `TotalMap<Customer, Bool>`.
            let perId: Bool
        }
        var constraintInputs: Set<String> = []
        var transitionInputs: Set<String> = []
        /// The check calls each Swift declaration and reports its formal name in the same order.
        package var constraints: [(formalName: String, swiftName: String)] = []
        package var actionConstraints: [(formalName: String, swiftName: String)] = []
        package var assumptions: [String] = []
        /// The property of each `@StateView`, by formal name.
        package var views: [String: String] = [:]
        /// The Swift type each `@StateView` property declares, by the property's name.
        package var viewTypes: [String: String] = [:]
        /// The Swift name of each @Fairness property, by formal name.
        package var fairnessGroups: [String: String] = [:]
        /// The fairness rules with `on:` or `preserving:` (`StructModelSyntax.fairnessProjections`).
        package var fairnessProjections: [FairnessProjection] = []
    }

    package init(typeName: String) {
        self.typeName = typeName
    }
}

extension SwiftTLACheckedModel.Model.Process {
    var turns: [Plan.Turn] { plan?.turns ?? [] }
}

/// The emitter's one input: the compiled program and the surface the parse read from the Swift source.
package final class MacroCompilation: Sendable {
    package let program: IRProgram
    package let surface: GeneratedSurface
    /// A turn of a process: the process, by its place among the model's processes, and the turn's place in its plan.
    struct ProcessTurn: Hashable {
        let process: Int
        let index: Int
    }
    typealias Method = (name: String, labels: [String?], turn: ProcessTurn?)
    let methods: [GeneratedMachineAPI.Action.Step: Method]
    /// The actions of each process's turns, in the order of its turns.
    let processTurnActions: [[GeneratedMachineAPI.Action]]
    /// Each process's turns in reading order, then the processes in reading order: the machine's inside steps.
    package var insideTurnActions: [GeneratedMachineAPI.Action] { processTurnActions.flatMap { $0 } }
    typealias Input = (action: GeneratedMachineAPI.Action, method: Method)
    let inputActions: [Input]
    package let terminalActionName: String?

    /// Whether the machine can run as a member of a system: a struct model of `@Action` methods, a `@Process`, both, or
    /// neither (the own part of a model whose only own steps are `@Outputs` methods),
    /// with or without a Configuration. Its snapshot holds nothing outside State but the requests of its last step and, for a
    /// model with a process, where the process stands: the system keeps that as it is.
    /// The process's turns are the member's inside steps. The gate's checked fields are only those: stored state, the
    /// outputs, member storage (an own part's) and a process's position and kept values, so every struct model is one.
    package var isSystemMember: Bool { namespace }
    let api: GeneratedMachineAPI
    /// The steps whose enabledness the generated machine answers: those the model reads.
    var enabledSteps: Set<GeneratedMachineAPI.Action.Step> {
        let read = checked.actionsWhoseEnablednessIsRead
        return Set(api.actions.lazy.filter { $0.checkedIndex.map(read.contains) == true }.map(\.step))
    }

    /// The gate's checked model of the declaration, which the machine reads in place of the lowered program's layout.
    package let checked: SwiftTLACheckedModel.Model
    /// The export's name for each declaration of `checked` (`MacroCompilation+FormalNames.swift`).
    package let formalNames: FormalNames
    /// What a validation scenario was generated from (`_compilationIdentity`): a digest of the gate's checked model.
    package let identity: CompilationIdentity

    package init(program: IRProgram, surface: GeneratedSurface) throws {
        guard let checked = surface.checked else {
            throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                path: "model.\(surface.typeName)", expected: "the gate's checked model of the declaration",
                actual: "the gate read no model from \(surface.typeName)",
                nextSafeAction: "Fix the gate's diagnostics for \(surface.typeName). If it names a type declared in another file, "
                    + "build the target with the SwiftTLAGate plugin.")
        }
        self.checked = checked
        do {
            formalNames = try FormalNames(checked)
        } catch {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .validation,
                path: "model.\(surface.typeName)", expected: "a model the TLA+ export can name",
                actual: String(describing: error), nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let digest = SHA256.hash(data: (try? encoder.encode(checked)) ?? Data())
        identity = CompilationIdentity(value: digest.map { String(format: "%02x", $0) }.joined())
        self.program = program
        self.surface = surface
        let authored = surface.authoredStruct
        let processes = authored?.processes ?? []
        api = try GeneratedMachineAPI(checked: checked, methods: Set((authored?.actions ?? [:]).keys),
            processes: processes, actionCases: surface.actionCases)
        var places: [Int: ProcessTurn] = [:]
        for (ordinal, process) in processes.enumerated() {
            for (index, step) in process.steps.enumerated() { places[step] = .init(process: ordinal, index: index) }
        }
        var ordered = processes.map { [GeneratedMachineAPI.Action?](repeating: nil, count: $0.turns.count) }
        var inputs: [Input] = []
        var methods: [GeneratedMachineAPI.Action.Step: Method] = [:]
        var terminal: String?
        for entry in api.actions {
            guard let index = entry.checkedIndex else {
                terminal = entry.swiftIdentifier
                if !processes.isEmpty { methods[entry.step] = ("_swiftTLATerminating", [], nil) }
                continue
            }
            let name = checked.actions[index].name.unescapedSwift
            if let place = places[index] {
                let turn = processes[place.process].turns[place.index]
                ordered[place.process][place.index] = entry
                methods[entry.step] = (turn.name, turn.inputs.map(\.label), place)
            } else if let method = authored?.actions[name], method.labels.count == entry.bindings.count {
                let input: Method = (name, method.labels, nil)
                methods[entry.step] = input
                inputs.append((entry, input))
            }
        }
        self.methods = methods
        inputActions = inputs
        terminalActionName = terminal
        processTurnActions = ordered.map { $0.compactMap { $0 } }
    }

    var branchLocations: [Int: String] { surface.branchLocations }
    var supportsPublicActions: Bool {
        namespace && authoredHeader?.actions != nil && !api.actions.isEmpty
    }
    package var isParameterlessRefinementTarget: Bool { surface.isParameterlessRefinementTarget }
    var sourceSetIdentities: Set<String> { surface.sourceSetIdentities }
    var sharedTypeNames: Set<String> { surface.sharedTypeNames }
    var constrainedConfigurationFields: Set<String> { surface.constrainedConfigurationFields }
    var authoredConfigurationTypes: [String: AuthoredSwiftType] { surface.authoredConfigurationTypes }
    var authoredHeader: SpecTypeHeader? { surface.authoredHeader }
    var effectsType: String? { surface.effectsType }
    var typeName: String { surface.typeName }
    var namespace: Bool { surface.namespace }

    /// Some fairness is strong: an action's or a process's (`@Fair(.strong)`), a `@Fairness` group's or the model's own.
    var requiresOldestFirst: Bool {
        let strong: Set<Model.Fairness> = [.strong, .strongEach]
        return checked.actions.contains { strong.contains($0.fairness) } || strong.contains(checked.nextFairness)
            || checked.fairnessGroups.contains(where: \.strong)
    }
    var directOwner: Bool { surface.isOwnPart }
    /// The checked field the lowered program lays out as `variable`: an authored stored property by its name, the outputs
    /// by their storage, a process's counter as that process's position, and a kept value or waiting flag by the name
    /// the plan stores it under. `nil` for the outputs slot of a model that holds a member, which the gate does not keep.
    /// Only call sites that still hold a lowered `VariableID` use it; it goes with the lowered program.
    package func field(of variable: VariableID) -> FieldID? {
        let declaration = program.layout.variables[variable.ordinal].declaration
        let fields = checked.fields
        let index: Int?
        switch declaration.origin {
        case .source:
            index = fields.firstIndex { $0.storage == .state && $0.name.unescapedSwift == declaration.name }
        case .programCounter:
            let processes = surface.authoredStruct?.processes ?? []
            let process = processes.count > 1
                ? processes.first { AlgorithmLowerer.counterName(ofProcess: $0.formalName) == declaration.name }
                : processes.first
            index = process?.position.index
        default:
            let plans = (surface.authoredStruct?.processes ?? []).compactMap(\.plan)
            if declaration.name == TransitionEffectCall.root {
                index = fields.firstIndex { $0.storage == .effects }
            } else if let local = plans.flatMap(\.locals).first(where: { $0.storageName == declaration.name }) {
                index = local.field.index
            } else if let plan = plans.first(where: { $0.waitingStorageName == declaration.name }), let waiting = plan.waiting {
                index = waiting.index
            } else {
                index = fields.firstIndex { ($0.name.tla ?? $0.name.swift) == declaration.name }
            }
        }
        return index.map(FieldID.init)
    }

    /// Only actual snapshot storage travels through a refinement. A single
    /// unconditional loop can have a process without a stored program counter.
    var carriedFields: [CompiledVariableLayout] {
        guard surface.authoredStruct != nil, !surface.isOwnPart else { return [] }
        return storedVariables.filter { !$0.exposesPublicState }
    }

    /// The lowered variables the machine stores: each field of the checked model, and the journal of a step's effects.
    /// A procedure's saved frame (its stack of calls and its argument slots) has no checked field: the gate's plan
    /// inlines each call, so where the process stands says which call it is in. The export keeps no frame either.
    var storedVariables: [CompiledVariableLayout] {
        program.layout.variables.filter { field(of: $0.id) != nil || $0.declaration.name == TransitionEffectCall.root }
    }

    package var carriesStorage: Bool { !carriedFields.isEmpty }
    package var projectsState: Bool { !storedVariables.isEmpty }

    /// The model has state or steps: the gate's fields (the author's, a process's position and kept locals, the
    /// outputs) or actions (inputs and process turns).
    package var hasMachine: Bool {
        !checked.fields.isEmpty || !checked.actions.isEmpty || effectsType != nil
    }

    /// Use the registered type of the authored actions. A holder's Machine.Action
    /// also carries deliveries and member turns.
    var inputActionType: String {
        if surface.isOwnPart, let actions = authoredHeader?.actions { return actions }
        return "Action"
    }

    /// The stored properties the State macro compares by formal value: those of an enum with aliased cases
    /// (`ModelType.hasAliasedCases`). Everything else compares by Swift equality.
    package var authoredStateIdentityFields: [String] {
        checked.fields.filter { $0.storage == .state && $0.type.hasAliasedCases }.map(\.name.unescapedSwift)
    }

    /// The TLA+ name the export gives each State field whose name differs from its Swift name, such as `Init__2` for
    /// a field `Init`. The state record writes these into `fieldIdentities`, so the export and the State agree.
    package var authoredStateFormalNames: [(field: String, formal: String)] {
        api.variables.compactMap { field in
            let formal = formalName(of: field.id)
            return formal == field.argumentLabel ? nil : (field: field.argumentLabel, formal: formal)
        }
    }

    /// The settings the Configuration macro compares by formal value: those of an enum with aliased cases.
    package var authoredConfigurationIdentityFields: [String] {
        checked.settings.filter(\.type.hasAliasedCases).map(\.name.unescapedSwift)
    }

    /// For each action with a parameter of an enum with aliased cases, the positions of those parameters in its
    /// `Action` case: the generated `Action` compares them by formal value.
    package var authoredActionIdentityPayloads: [(name: String, positions: [Int])] {
        api.actions.compactMap { action in
            let parameters = action.checkedIndex.map { checked.actions[$0].parameters } ?? []
            let positions = parameters.indices.filter { parameters[$0].type.hasAliasedCases }
            guard !positions.isEmpty else { return nil }
            return (action.swiftIdentifier.filter { $0 != "`" }, positions)
        }
    }
}

/// The Swift backend's entry point: emits a model's generated Swift members through `SwiftEmitter`.
package enum SwiftBackend {
    /// What a caller that awaits one of the model's actions names on the model's struct, whether or not the model has
    /// members: the request, the answer's type, an optional answer's present value, and the operation the request
    /// names, spelled as TLA+ spells the action.
    package static func answerMembers(for compilation: MacroCompilation, holder: Bool) throws -> [DeclSyntax] {
        let types = try compilation.api.actions.flatMap { action -> [DeclSyntax] in
            guard let method = compilation.methods[action.step]?.name,
                  let answer = compilation.surface.authoredStruct?.actions[method], let type = answer.resultType else { return [] }
            let operation = try compilation.formalName(of: action)
            return ["public typealias _LinkedResult_\(raw: method) = \(raw: type)"]
                + (answer.presentType.map { ["public typealias _LinkedPresent_\(raw: method) = \(raw: $0)"] } ?? [])
                + ["public static var _LinkedOperation_\(raw: method): String { \(literal: operation) }"]
        }
        return try SwiftEmitter(model: compilation).linkedRequestMembers(holder: holder).map { DeclSyntax(stringLiteral: $0) } + types
    }

    package static func members(for compilation: MacroCompilation) throws -> [DeclSyntax] {
        // Emission also parses generated declarations. A caller on a cooperative worker
        // can have less stack than the parser needs for a nested action.
        try AuthoredSwiftSource.withCompilerStack { try emitMembers(for: compilation) }
    }

    private static func emitMembers(for compilation: MacroCompilation) throws -> [DeclSyntax] {
        guard !compilation.directOwner else {
            throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                path: "model.\(compilation.typeName)", expected: "a standalone model",
                actual: "a holder's storage projection", nextSafeAction: "Emit the complete composed system.")
        }
        var emitter = SwiftEmitter(model: compilation)
        if !compilation.hasMachine {
            return try emitter.assumptionMembers()
        }
        var domains: [DeclSyntax] = []
        var members = try emitter.machineMembers(domains: &domains)
        if compilation.isParameterlessRefinementTarget { members += try emitter.parameterlessRefinementTarget() }
        members += domains
        guard compilation.namespace else { return members }
        var declarations = compilation.surface.emitsValueStep ? try emitter.valueStepMembers() : []
        // A holder calls its child's authored actions even when the child needs
        // a machine to run its own process. Reuse the same facts as value dispatch.
        if compilation.isSystemMember {
            let chooses = compilation.surface.authoredStruct?.choosingInputs.isEmpty != true
            declarations.append("public static var _inputCanChoose: SwiftTLA.TLAValue.BooleanLiteralType { \(raw: String(chooses)) }")
        }
        if compilation.requiresOldestFirst {
            declarations.append("public static var _requiresOldestFirst: SwiftTLA.TLAValue.BooleanLiteralType { true }")
        }
        declarations.append("public static var _checkerSubject: Self.Type { Self.self }")
        if let effects = compilation.effectsType {
            declarations.append("public typealias Effects = \(raw: effects).Declaration")
        }
        if compilation.authoredHeader?.serviceNeeds.isEmpty == false, !compilation.api.actions.isEmpty {
            declarations.append("public typealias Gateway = any \(raw: compilation.typeName).Services")
        }
        let queries = emitter.invariantQueries
        if !queries.isEmpty { declarations += try nativeDeclarations(queries) }
        let kept = emitter.keptDeclarations()
        if !kept.isEmpty { declarations += try nativeDeclarations(kept) }
        return (members + declarations).map {
            $0.leadingTrivia.isEmpty ? $0.with(\.leadingTrivia, .newline) : $0
        }
    }
}
