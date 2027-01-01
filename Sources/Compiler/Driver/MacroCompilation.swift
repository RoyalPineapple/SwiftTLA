import Crypto
import Foundation
import enum SwiftTLAGateCore.Gate
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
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
    /// The resolved types of local declarations with a possible authored `==` or `hash(into:)` witness.
    package var customEqualityTypes: Set<CompiledValueType> = []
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
        /// The getter and evaluation context of each `@StateView`, by formal name.
        package var views: [String: String] = [:]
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

    /// The names used by the PlusCal snapshot for a procedure's numbered arguments.
    var procedureSlots: [String: Int]? {
        guard let plan, plan.storesFrames else { return nil }
        let count = plan.turns.compactMap { $0.frame?.arguments.count }.max() ?? 0
        return Dictionary(uniqueKeysWithValues: (0..<count).map { (AlgorithmProcedureParameterModel.rootName(at: $0), $0) })
    }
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
    let methods: [ActionID: Method]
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
    /// The set and dictionary types that generated code computes with as the author's Swift `Set` and
    /// `Dictionary`, and those it computes with as `FormalSet` and `FormalDictionary`, where the author's
    /// spelling decides. Every other collection type keeps the default: formal identity exactly when its
    /// members contain one of the model's own types.
    package let swiftCollections: Set<CompiledValueType>
    package let formalCollections: Set<CompiledValueType>
    /// The integer-keyed function types the author stores only as `ZeroBasedSequence`; generated code computes with it.
    package let zeroBasedCollections: Set<CompiledValueType>

    /// Actions whose enabledness is read by a compiled native consumer.
    var nativeEnabledActionIDs: Set<ActionID> {
        let clauses = program.behavior.constraints + program.behavior.actionConstraints
        var ids = Set(clauses.compactMap(\.loweredQuery).flatMap(\.enabledActions))
        for action in api.actions {
            ids.formUnion(program.behavior.enabledActionDependencies[action.compiledAction] ?? [])
        }
        var enabled = surface.authoredStruct?.constraintInputs ?? []
        if let authored = surface.authoredStruct { enabled.formUnion(authored.transitionInputs) }
        for property in program.behavior.invariants + program.behavior.reachabilityProperties {
            let key = program.layout.stateProperties[property.id.ordinal].declaration.name
            let owner = surface.authoredStruct
            if let inputs = (owner?.invariants[key] ?? owner?.reachable[key])?.enabledInputs {
                enabled.formUnion(inputs)
            } else if let query = property.loweredQuery {
                ids.formUnion(query.enabledActions)
            }
        }
        for input in inputActions where enabled.contains(input.method.name) { ids.insert(input.action.compiledAction) }
        for predicate in program.behavior.temporalProperties.flatMap({ $0.expression.predicates }) {
            ids.formUnion(predicate.enabledActions)
        }
        for mapping in program.generatedRefinements.flatMap(\.state) {
            ids.formUnion(mapping.value.enabledActions)
        }
        for condition in program.behavior.fairness {
            ids.formUnion(condition.enabledActions)
        }
        return ids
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
        api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions,
            actionCases: surface.actionCases)
        let authored = surface.authoredStruct
        let processes = authored?.processes ?? []
        var indices: [String: ProcessTurn] = [:]
        for (ordinal, process) in processes.enumerated() {
            for index in process.turns.indices { indices[process.turns[index].action] = .init(process: ordinal, index: index) }
        }
        var ordered = processes.map { [GeneratedMachineAPI.Action?](repeating: nil, count: $0.turns.count) }
        var inputs: [Input] = []
        var methods: [ActionID: Method] = [:]
        var terminal: String?
        for entry in api.actions {
            let id = entry.compiledAction
            let action = program[id]
            if case .authoredTurn(let reference) = action.body {
                let matches: Bool
                switch reference.position {
                case .input:
                    matches = surface.isOwnPart && indices[action.declaration.name] == nil
                        && surface.actionCases[action.declaration.name]?.name == reference.method
                        && authored?.actions[reference.method]?.labels.count == action.bindings.count
                case .process(let owner, let index):
                    matches = processes.indices.contains(owner) && processes[owner].turns.indices.contains(index)
                        && processes[owner].turns[index].action == action.declaration.name
                        && processes[owner].turns[index].name == reference.method
                }
                guard matches, authored?.turnIdentity == reference.identity, !action.isTermination else {
                    throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                        path: "actions.\(action.declaration.name)", expected: "the checked method and its process position",
                        actual: "a turn from another process or declaration", nextSafeAction: "Recompile the model declaration.")
                }
            } else if !action.isTermination && (surface.isOwnPart || indices[action.declaration.name] != nil) {
                throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                    path: "actions.\(action.declaration.name)", expected: "a checked process turn",
                    actual: "a missing method reference", nextSafeAction: "Recompile the model declaration.")
            }
            if let place = indices[action.declaration.name] {
                let turn = processes[place.process].turns[place.index]
                ordered[place.process][place.index] = entry
                methods[id] = (turn.name, turn.inputs.map(\.label), place)
            } else if action.isTermination {
                terminal = entry.swiftIdentifier
                if !processes.isEmpty { methods[id] = ("_swiftTLATerminating", [], nil) }
            } else {
                let name = surface.actionCases[action.declaration.name]?.name ?? action.declaration.name
                if let method = authored?.actions[name], method.labels.count == action.bindings.count {
                    let input: Method = (name, method.labels, nil)
                    methods[id] = input
                    inputs.append((entry, input))
                }
            }
        }
        self.methods = methods
        inputActions = inputs
        terminalActionName = terminal
        processTurnActions = ordered.map { $0.compactMap { $0 } }
        try Self.requireAuthoredSteps(program: program, surface: surface)
        (swiftCollections, formalCollections, zeroBasedCollections) = try Self.collectionSpellings(program: program, surface: surface)
        try Self.rejectCustomEquality(program: program, surface: surface)
        try Self.rejectFormalCollisions(program: program, surface: surface)
    }

    /// The machine steps by calling the author's own methods: the model must be a struct whose whole state is its
    /// stored properties, where the process stands, the procedure calls the machine follows and the requests of a step.
    private static func requireAuthoredSteps(program: IRProgram, surface: GeneratedSurface) throws {
        guard let authored = surface.authoredStruct else {
            // A model with no state and no actions has no step.
            guard program.layout.variables.isEmpty && program.behavior.actions.isEmpty else {
                throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                    path: "model.\(surface.typeName)", expected: "a @TLAModel struct whose @Action methods the machine calls",
                    actual: "\(surface.typeName) is not a @TLAModel struct with stored state and @Action methods",
                    nextSafeAction: "Write \(surface.typeName) as a @TLAModel struct: its stored properties are the state, "
                        + "its @Action methods the steps.")
            }
            return
        }
        for variable in program.layout.variables {
            let declaration = variable.declaration
            if declaration.origin == .source || declaration.name == TransitionEffectCall.root
                || (declaration.origin == .programCounter && !authored.processes.isEmpty)
                || (declaration.origin == .compiler && authored.processes.contains { process in
                    process.plan?.locals.contains { $0.storageName == declaration.name } == true
                        || declaration.name == process.plan?.waitingStorageName
                })
                || authored.processes.contains(where: {
                    isProcedureVariable(variable, program: program, slots: $0.procedureSlots)
                }) { continue }
            throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                path: "variables.\(declaration.name)", expected: "state the author's struct stores or the machine follows",
                actual: "state variable '\(declaration.name)' is no stored property of \(surface.typeName), and the machine "
                    + "cannot follow it while it calls the author's methods",
                nextSafeAction: "Store '\(declaration.name)' as a stored property of \(surface.typeName), "
                    + "or write the process without the construct that declares it.")
        }
    }

    /// Whether `variable` is the procedure stack or a parameter slot that the authored step sets from the turn it reaches.
    /// The step builds the frames as records, so the stack must hold a sequence of records, one for each process or alone.
    private static func isProcedureVariable(
        _ variable: CompiledVariableLayout, program: IRProgram, slots: [String: Int]?
    ) -> Bool {
        guard let slots else { return false }
        switch variable.declaration.origin {
        case .procedureStack:
            var type = program.variableTypes[variable.id]
            if case .dictionary(_, let value)? = type { type = value }
            guard case .array(let frame)? = type, let fields = frame.recordFields else { return false }
            let names = fields.map(\.name)
            return Set(names) == Set([CompilerControlSymbol.procedure.rawValue, CompilerControlSymbol.programCounter.rawValue])
                .union(slots.keys) && names.count == Set(names).count
        case .compiler:
            return slots[variable.declaration.name] != nil
        default:
            return false
        }
    }

    /// The machine computes with Swift `Set` and `Dictionary`, so every member of a set and every key and value
    /// of a function in the model must have Swift equality that is its TLA+ equality.
    private static func rejectFormalCollisions(program: IRProgram, surface: GeneratedSurface) throws {
        var pending = Array(program.variableTypes.values) + Array(program.bindingTypes.values)
        var visited: Set<CompiledValueType> = []
        while let type = pending.popLast() {
            guard visited.insert(type).inserted else { continue }
            pending.append(contentsOf: type.components)
            let members: [CompiledValueType] = switch type {
            case .set(let element): [element]
            case .dictionary(let key, let value): [key, value]
            default: []
            }
            if let member = members.first(where: { !swiftEqualityIsFormal($0, program: program, surface: surface) }) {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                    path: "types.\(type.swiftType)", expected: "members whose Swift == is their TLA+ equality",
                    actual: "\(member.swiftType) has distinct Swift values with one TLA+ value",
                    nextSafeAction: "Make every distinct Swift value of \(member.swiftType) a distinct TLA+ value.")
            }
        }
    }

    /// A value in model state compares by its formal identity, so a type whose Swift equality is the author's own
    /// cannot be stored: generated code could not keep both.
    private static func rejectCustomEquality(program: IRProgram, surface: GeneratedSurface) throws {
        guard !surface.customEqualityTypes.isEmpty else { return }
        var pending = Array(program.variableTypes.values) + Array(program.bindingTypes.values)
        var visited: Set<CompiledValueType> = []
        while let type = pending.popLast() {
            guard visited.insert(type).inserted else { continue }
            let name: String? = switch type {
            case .named(let name): name.hasSuffix("?") ? String(name.dropLast()) : name
            case .nominalRecord(let name, _): name
            default: nil
            }
            if let name, surface.customEqualityTypes.contains(type) {
                // Only the model's own declarations are listed. A struct model's members are read apart from the struct,
                // so their resolved names lack the owner; name the type as Swift does.
                let qualified = name.hasPrefix(surface.typeName + ".") ? name : surface.typeName + "." + name
                throw CompilationDiagnostic(code: .customEqualityInModelState, stage: .validation,
                    path: "types.\(qualified)", expected: "a type that compares by its formal identity",
                    actual: "\(name) writes its own == or hash(into:)",
                    nextSafeAction: "Remove the hand-written == and hash(into:) from \(name); "
                        + "model state compares every value by its formal identity.")
            }
            pending.append(contentsOf: type.components)
        }
    }

    private enum CollectionSpelling { case swift, formal, zeroBased }

    /// Collects the author's spelling of every set and dictionary type in the model's State, Configuration and
    /// records. A type spelled one way everywhere is computed that way, when its Swift form is sound: a Swift
    /// `Set` or `Dictionary` only of members whose Swift equality is their formal equality.
    private static func collectionSpellings(program: IRProgram, surface: GeneratedSurface) throws
        -> (swift: Set<CompiledValueType>, formal: Set<CompiledValueType>, zeroBased: Set<CompiledValueType>) {
        var spellings: [CompiledValueType: Set<CollectionSpelling>] = [:]
        var visitedRecords: Set<CompiledValueType> = []
        func walk(_ type: CompiledValueType, _ authored: AuthoredSwiftType) {
            switch (type, authored) {
            case (.set(let element), .swiftSet(let member)):
                spellings[type, default: []].insert(.swift)
                walk(element, member)
            case (.set(let element), .formalSet(let member)):
                spellings[type, default: []].insert(.formal)
                walk(element, member)
            // A `TotalMap` stores a Swift `Dictionary`, and the machine computes with that dictionary.
            case (.dictionary(let key, let value), .swiftDictionary(let keyType, let valueType)),
                 (.dictionary(let key, let value), .totalMap(let keyType, let valueType)):
                spellings[type, default: []].insert(.swift)
                walk(key, keyType)
                walk(value, valueType)
            case (.dictionary(let key, let value), .formalDictionary(let keyType, let valueType)):
                spellings[type, default: []].insert(.formal)
                walk(key, keyType)
                walk(value, valueType)
            case (.dictionary(_, let value), .zeroBasedSequence(let element)):
                spellings[type, default: []].insert(.zeroBased)
                walk(value, element)
            case (.array(let element), .array(let member)):
                walk(element, member)
            case (.tuple(let elements), .tuple(let members)) where elements.count == members.count:
                for (element, member) in zip(elements, members) { walk(element, member) }
            case (.oneOf(let first, let second), .oneOf(let firstType, let secondType)):
                walk(first, firstType)
                walk(second, secondType)
            case (.nominalRecord(_, let fields), .nominal):
                guard visitedRecords.insert(type).inserted, let authoredFields = surface.authoredRecords[type]?.fields else { return }
                for field in fields {
                    if let fieldType = authoredFields[field.name] { walk(field.type, fieldType) }
                }
            default: break
            }
        }
        if surface.authoredHeader?.state != nil {
            for variable in program.layout.variables {
                if let authored = variable.authoredSwiftType, let type = program.variableTypes[variable.id] { walk(type, authored) }
            }
        }
        for parameter in program.layout.parameters {
            if let authored = surface.authoredConfigurationTypes[parameter.reference.name],
               let type = program.bindingTypes[parameter.binder] { walk(type, authored) }
        }
        for record in surface.authoredRecords.keys { walk(record, .nominal("")) }
        // The first conflict in spelling order, so the same model always reports the same one.
        if let (type, spelled) = spellings.filter({ $0.value.count > 1 }).min(by: { $0.key.swiftType < $1.key.swiftType }) {
            let names = spelled.map { spelling -> String in
                switch spelling {
                case .swift: "a Swift Set, Dictionary or TotalMap"
                case .formal: "a FormalSet or FormalDictionary"
                case .zeroBased: "a ZeroBasedSequence"
                }
            }.sorted()
            throw CompilationDiagnostic(code: .mixedCollectionSpelling, stage: .validation,
                path: "types.\(type.swiftType)", expected: "one spelling of each collection type in a model",
                actual: names.joined(separator: " and "),
                nextSafeAction: "Spell every \(type.swiftType) in this model's State, Configuration and records the same way.")
        }
        var swift: Set<CompiledValueType> = [], formal: Set<CompiledValueType> = [], zeroBased: Set<CompiledValueType> = []
        for (type, spelled) in spellings {
            if spelled == [.zeroBased] {
                zeroBased.insert(type)
                continue
            }
            if spelled == [.formal] {
                formal.insert(type)
                continue
            }
            // `rejectFormalCollisions` has checked that the members' Swift equality is their formal equality.
            swift.insert(type)
        }
        return (swift, formal, zeroBased)
    }

    /// Swift `==` and `hash(into:)` of the Swift type the model stores for `type` agree with formal equality.
    private static func swiftEqualityIsFormal(_ type: CompiledValueType, program: IRProgram, surface: GeneratedSurface) -> Bool {
        var visiting: Set<String> = []
        return swiftEqualityIsFormal(type, program: program, surface: surface, visiting: &visiting)
    }

    private static func swiftEqualityIsFormal(_ type: CompiledValueType, program: IRProgram, surface: GeneratedSurface,
                                              visiting: inout Set<String>) -> Bool {
        switch type {
        // A type parameter is bound to a value type whose Swift equality is its formal equality.
        case .int, .bool, .string, .modelValue, .parameter, .controlLocation, .finite: return true
        // Types the emitter declares itself compare structurally, as the machine always has.
        case .record(let fields):
            return fields.allSatisfy { swiftEqualityIsFormal($0.type, program: program, surface: surface, visiting: &visiting) }
        case .union(let alternatives):
            return alternatives.allSatisfy { swiftEqualityIsFormal($0, program: program, surface: surface, visiting: &visiting) }
        case .named(let name):
            guard !surface.customEqualityTypes.contains(type) else { return false }
            // An enum with payloads is a record tagged with its case: distinct tags, and payloads that compare
            // formally, make Swift's equality its formal equality. A variant that holds itself is assumed to,
            // while its own payloads are checked.
            if let variant = program.enums.variants[name] {
                guard Set(variant.cases.map(\.tag)).count == variant.cases.count else { return false }
                guard visiting.insert(name).inserted else { return true }
                defer { visiting.remove(name) }
                return variant.cases.flatMap(\.payload).allSatisfy {
                    swiftEqualityIsFormal($0, program: program, surface: surface, visiting: &visiting)
                }
            }
            // Two cases with one formal value are distinct Swift values.
            guard let cases = program.enums.cases[name] else { return false }
            return Set(cases.map(\.value)).count == cases.count
        case .nominalRecord(_, let fields):
            guard !surface.customEqualityTypes.contains(type), surface.authoredRecords[type] != nil else { return false }
            return fields.allSatisfy { swiftEqualityIsFormal($0.type, program: program, surface: surface, visiting: &visiting) }
        case .array(let element), .set(let element):
            return swiftEqualityIsFormal(element, program: program, surface: surface, visiting: &visiting)
        case .dictionary(let key, let value):
            return swiftEqualityIsFormal(key, program: program, surface: surface, visiting: &visiting)
                && swiftEqualityIsFormal(value, program: program, surface: surface, visiting: &visiting)
        case .tuple(let elements):
            return elements.allSatisfy { swiftEqualityIsFormal($0, program: program, surface: surface, visiting: &visiting) }
        case .oneOf(let first, let second):
            // Two alternatives never equal in Swift must never hold one formal value.
            return swiftEqualityIsFormal(first, program: program, surface: surface, visiting: &visiting)
                && swiftEqualityIsFormal(second, program: program, surface: surface, visiting: &visiting)
                && (try? CompiledValueType.preservingUnion(first, second, namedDomains: program.enums.domains)) != nil
        default: return false
        }
    }

    var branchLocations: [Int: String] { surface.branchLocations }
    var supportsPublicActions: Bool {
        namespace && authoredHeader?.actions != nil && !api.actions.isEmpty
    }
    package var isParameterlessRefinementTarget: Bool { surface.isParameterlessRefinementTarget }
    /// Every record the model declares is stored as the author's own struct.
    var authoredStorageRecords: Set<CompiledValueType> { Set(surface.authoredRecords.keys) }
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
    /// Only actual snapshot storage travels through a refinement. A single
    /// unconditional loop can have a process without a stored program counter.
    var carriedFields: [CompiledVariableLayout] {
        guard surface.authoredStruct != nil, !surface.isOwnPart else { return [] }
        return program.layout.variables.filter { !$0.exposesPublicState }
    }

    package var carriesStorage: Bool { !carriedFields.isEmpty }
    package var projectsState: Bool { !program.layout.variables.isEmpty }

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

    package func containsSourceNominal(_ type: CompiledValueType) -> Bool {
        var pending = [type]
        while let value = pending.popLast() {
            if case .nominalRecord = value { return true }
            if case .named(let name) = value, program.enums.cases[name] != nil { return true }
            pending.append(contentsOf: value.components)
        }
        return false
    }

    // The State and Configuration macros apply formal equality only where Swift enum tags can alias.
    package var authoredStateIdentityFields: [String] {
        api.variables.compactMap { field in
            guard let type = program.variableTypes[field.id], program.enums.hasAliasedCases(type) else { return nil }
            return field.argumentLabel
        }
    }

    /// The TLA+ name the export gives each State field whose name differs from its Swift name, such as `Init__2` for
    /// a field `Init`. The state record writes these into `fieldIdentities`, so the export and the State agree.
    package var authoredStateFormalNames: [(field: String, formal: String)] {
        api.variables.compactMap { field in
            let formal = formalName(of: field.id)
            return formal == field.argumentLabel ? nil : (field: field.argumentLabel, formal: formal)
        }
    }

    package var authoredConfigurationIdentityFields: [String] {
        program.layout.parameters.compactMap { parameter in
            guard let type = program.bindingTypes[parameter.binder], program.enums.hasAliasedCases(type) else { return nil }
            return parameter.reference.name
        }
    }

    package var authoredActionIdentityPayloads: [(name: String, positions: [Int])] {
        api.actions.compactMap { action in
            let positions: [Int] = action.bindings.filter(\.isPublic).enumerated().compactMap { position, binding in
                guard let type = program.bindingTypes[binding.binder], program.enums.hasAliasedCases(type) else { return nil }
                return position
            }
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
        let types = try compilation.api.actions.flatMap { api -> [DeclSyntax] in
            let action = compilation.program[api.compiledAction]
            guard let method = compilation.methods[action.id]?.name,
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
