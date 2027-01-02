import Foundation
import enum SwiftTLAGateCore.Gate
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLAFormalStrings
import typealias SwiftTLACheckedModel.FieldID
import struct SwiftTLACheckedModel.Model
import enum SwiftTLACheckedModel.ModelType
import struct SwiftTLACheckedModel.Name
import struct SwiftTLACheckedModel.SourceSpan
import struct SwiftTLAExport.FormalNames

/// What the generated Swift takes from the model's Swift source beyond the gate's checked model: Swift spellings and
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
    /// One case per formal action. Keep the Swift identifier exactly as declared,
    /// including any backticks needed when the generated machine references it.
    package struct ActionCase: Sendable, Equatable {
        package let identifier: String
        package let labels: [String]
        package var name: String { Name.unescaped(identifier) }
    }
    package var actionCases: [String: ActionCase] = [:]
    package var constrainedConfigurationFields: Set<String> = []
    /// The settings whose `@In(\\Self.name)` takes its values from an earlier setting, by setting name.
    package var settingDomainSettings: [String: String] = [:]
    /// The stored properties the author declares as a `ZeroBasedSequence`, by name: their keys must stay `0..<count`.
    package var zeroBasedSequenceFields: Set<String> = []
    /// The stored properties the author declares as a `FormalString`, which keeps its exact spelling: the start leaves
    /// them as written, where it puts a Swift `String` in its canonical form.
    package var formalStringFields: Set<String> = []
    /// Visible model declarations that share a name with an emitted Swift collection type or constructor.
    var shadowedSwiftCollections: Set<String> = []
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
    /// A refinement the author declared (`@Refinement`): the check calls the author's property, which builds the target.
    package struct Refinement: Sendable {
        /// The refinement's formal name, which names its `Property` case.
        package let name: String
        /// The author's property that builds the target from this model's state.
        package let getter: String
        /// The target model's Swift type.
        package let target: String
        package let behavior: SwiftTLACheckedModel.Model.Refinement.Behavior
    }
    /// The refinements, in the order the author declared them.
    package var refinements: [Refinement] = []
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
        /// A rule for each participant: the Swift type of the rule's parameter, and the domain methods the macro writes
        /// for its `@In(values)`, if it has one.
        package var participant: (type: String, domain: String?)?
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
        /// The `@Action` methods by Swift name.
        package var actions: [String: Method]
        /// The generated method returning the domain of a process family.
        static let processDomainFunctionName = "_swiftTLAProcessDomain"
        /// The author's `@Process` functions in reading order, as the gate checked them. Only which processes the struct
        /// declares, and in what order, is read from this copy: the emitter takes every process fact from the checked
        /// model (`MacroCompilation.ownProcesses`), and the Swift-only spellings from `processFamilyTypes` and the syntax.
        package var processes: [SwiftTLACheckedModel.Model.Process] = []
        /// The type annotation of each stored state property that has one, by name, as the author wrote it.
        package var stateTypes: [String: String] = [:]
        /// The member type each process family's function takes, as the author wrote it; `nil` for a single process.
        package var processFamilyTypes: [String?] = []
        /// The receiver type supplies both the Swift reply case and its formal operation name.
        var linkedReplies: [String: (receiver: String, method: String)] = [:]
        /// One getter serves both the checker and any visible value queries.
        struct Claim: Sendable {
            let getter: String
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

/// The emitter's one input: the gate's checked model and the surface read from the Swift source.
package final class MacroCompilation: Sendable {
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
    /// The model's own processes (not its members'), in the order the author declared them, as the checked model states them.
    package let ownProcesses: [SwiftTLACheckedModel.Model.Process]

    let api: GeneratedMachineAPI
    /// The steps whose enabledness the generated machine answers: those the model reads.
    var enabledSteps: Set<GeneratedMachineAPI.Action.Step> {
        let read = checked.actionsWhoseEnablednessIsRead
        return Set(api.actions.lazy.filter { $0.checkedIndex.map(read.contains) == true }.map(\.step))
    }

    /// The gate's checked model of the declaration, which the machine reads.
    package let checked: SwiftTLACheckedModel.Model
    /// The export's name for each declaration of `checked` (`MacroCompilation+FormalNames.swift`).
    package let formalNames: FormalNames
    /// What a validation scenario was generated from (`_compilationIdentity`): a digest of the gate's checked model.
    package let identity: CompilationIdentity

    /// A TLA+ name the author asks for with `@TLAName` on a setting or a stored property is the export's name for it, so
    /// it must be a TLA+ identifier that TLA+ does not reserve and no earlier setting or property has. The author made
    /// the request, so the refusal names the declaration that asked for it.
    private static func requireAvailableNames(_ checked: Model, model: String) throws {
        let reserved = DeclarationNames.integers.union(DeclarationNames.sequences).union(DeclarationNames.finiteSets)
            .union(DeclarationNames.tlaPredefinedIdentifierNames).union(["Init", "Next", "Spec", "vars"])
        // Only what the author declared: the export renames a field it makes itself, such as a process's position.
        let authored = checked.fields.filter { field in
            switch field.storage {
            case .position, .carried, .effects, .queue: false
            case .state, .linked, .owned: true
            }
        }
        let declared = checked.settings.map(\.name) + authored.map(\.name)
        // A declaration without a request keeps its Swift name.
        var taken: [String: String] = [:]
        for name in declared where name.tla == nil { taken[name.unescapedSwift] = name.unescapedSwift }
        for name in declared {
            guard let requested = name.tla else { continue }
            let swift = name.unescapedSwift
            let reason: String? =
                if !DeclarationNames.isTLADeclarationName(requested) || DeclarationNames.tlaDeclarationStem(requested) != requested {
                    "which is not a TLA+ identifier"
                } else if reserved.contains(requested) {
                    "which TLA+ or the export already uses"
                } else if let other = taken[requested], other != swift {
                    "which `\(other)` already has"
                } else { nil }
            if let reason {
                throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .validation,
                    path: "model.\(model).\(swift)", expected: "a TLA+ name no other declaration has",
                    actual: "`\(swift)` asks for the TLA+ name '\(requested)', \(reason)",
                    nextSafeAction: "Give `\(swift)` another name in its `@TLAName`.")
            }
            taken[requested] = swift
        }
    }

    package init(surface: GeneratedSurface) throws {
        guard let checked = surface.checked else {
            throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                path: "model.\(surface.typeName)", expected: "the gate's checked model of the declaration",
                actual: "the gate read no model from \(surface.typeName)",
                nextSafeAction: "Fix the gate's diagnostics for \(surface.typeName). If it names a type declared in another file, "
                    + "build the target with the SwiftTLAGate plugin.")
        }
        self.checked = checked
        try Self.requireAvailableNames(checked, model: surface.typeName)
        do {
            formalNames = try FormalNames(checked)
        } catch {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .validation,
                path: "model.\(surface.typeName)", expected: "a model the TLA+ export can name",
                actual: String(describing: error), nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
        }
        // The identity follows what the model says, not where it was written: spans are left out.
        identity = CompilationIdentity(value: try ModelDigest.of(checked))
        self.surface = surface
        let authored = surface.authoredStruct
        // The authored copy says which processes are the struct's own; their facts come from the checked model.
        let processes = (authored?.processes ?? []).map { process in
            checked.processes.first { $0.path.isEmpty && $0.name.swift == process.name.swift } ?? process
        }
        ownProcesses = processes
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
        authoredHeader?.actions != nil && !api.actions.isEmpty
    }
    package var isParameterlessRefinementTarget: Bool { surface.isParameterlessRefinementTarget }
    var constrainedConfigurationFields: Set<String> { surface.constrainedConfigurationFields }
    var authoredHeader: SpecTypeHeader? { surface.authoredHeader }
    var effectsType: String? { surface.effectsType }
    var typeName: String { surface.typeName }

    /// Some fairness is strong: an action's or a process's (`@Fair(.strong)`), a `@Fairness` group's or the model's own.
    var requiresOldestFirst: Bool {
        let strong: Set<Model.Fairness> = [.strong, .strongEach]
        return checked.actions.contains { strong.contains($0.fairness) } || strong.contains(checked.nextFairness)
            || checked.fairnessGroups.contains(where: \.strong)
    }
    var directOwner: Bool { surface.isOwnPart }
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
        let emitter = SwiftEmitter(model: compilation)
        if !compilation.hasMachine {
            return try emitter.assumptionMembers()
        }
        var domains: [DeclSyntax] = []
        var members = try emitter.machineMembers(domains: &domains)
        if compilation.isParameterlessRefinementTarget { members += try emitter.parameterlessRefinementTarget() }
        members += domains
        var declarations = compilation.surface.emitsValueStep ? try emitter.valueStepMembers() : []
        // A holder calls its child's authored actions even when the child needs
        // a machine to run its own process. Reuse the same facts as value dispatch.
        let chooses = compilation.surface.authoredStruct?.choosingInputs.isEmpty != true
        declarations.append("public static var _inputCanChoose: SwiftTLA.TLAValue.BooleanLiteralType { \(raw: String(chooses)) }")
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
