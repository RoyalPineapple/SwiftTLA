import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model

/// What the generated Swift takes from the model's Swift source beyond its compiled program: Swift spellings and
/// storage choices, the registered header and the diagnostic locations.
///
/// It is computed from the parse in one place (`ModelSourceCompiler.surface`); nothing is read from syntax after that.
package struct GeneratedSurface: Sendable {
    package var typeName: String
    /// The model is an enum namespace whose generated machine is the nested `Machine`.
    package var namespace = false
    package var hasPublicActionDeclarations = false
    /// The Swift spelling of each action, keyed by its formal name.
    package var authoredActionNames: [String: String] = [:]
    /// Swift enum cases in the registered action type, including cases with no modeled step.
    package var authoredActionCases: Set<String> = []
    package var payloadLabels: [String: [String]] = [:]
    package var constrainedConfigurationFields: Set<String> = []
    /// The author's Swift type of each configuration field, by field name.
    package var authoredConfigurationTypes: [String: AuthoredSwiftType] = [:]
    package var sourceSetIdentities: Set<String> = []
    /// Visible model declarations that share a name with an emitted Swift collection type or constructor.
    var shadowedSwiftCollections: Set<String> = []
    /// The shared declarations (`@TLAShared`) of linked modules the model names. Each is a top-level Swift type.
    package var sharedTypeNames: Set<String> = []
    /// The author's Swift type of each field of each record the model declares, by the record's type.
    package var authoredRecordFields: [CompiledValueType: [String: AuthoredSwiftType]] = [:]
    /// The resolved types of local declarations with a possible authored `==` or `hash(into:)` witness.
    package var customEqualityTypes: Set<CompiledValueType> = []
    package var isParameterlessRefinementTarget = false
    /// The source location of each choice arm, keyed by the arm's ordinal among the model's arms.
    package var branchLocations: [Int: String] = [:]
    /// The Swift method of each action or process turn.
    package var actionLocations: [String: String] = [:]
    /// The authored location of each invariant, keyed by the source property name.
    package var invariantLocations: [String: String] = [:]
    package var effectsType: String?
    package var authoredHeader: SpecTypeHeader?
    /// The authored arguments of each `Expect`, by name.
    package var publicActionArguments: [String: String] = [:]
    /// Set when the model is the own part of a model with members: its machine is `OwnMachine`, the box `self` of the
    /// model's `Machine`.
    package var isOwnPart = false
    /// The author's struct, when the model is one: what the generated machine needs to build it and call its methods.
    package var authoredStruct: AuthoredStruct?

    package struct AuthoredStruct: Sendable {
        package struct Method: Sendable {
            /// The argument label of each parameter, `nil` for `_`.
            package var labels: [String?]
            /// For each parameter with `@In(values)`, the name of the methods of the author's struct the macro declares for
            /// the values and their membership (`StructModelSyntax.domainFunctions`); `nil` for a parameter without one.
            package var domains: [String?] = []
            /// Every point at which the method can refuse or throw comes before its first write, and it makes no choice
            /// (`InPlaceStepSyntax`). A run to completion takes such a step on the state it holds, in place.
            package var refusesBeforeWriting = false
        }

        /// The configuration inputs in the order the struct's initializer takes them.
        package var inputs: [String]
        /// The stored state properties that `State` holds, in the order `State`'s initializer takes them.
        package var state: [String]
        /// The empty value, `[]` or `[:]`, of each stored state property declared with an array, set or dictionary type,
        /// by name. A run to completion leaves it in the machine's own state while the author's struct it holds changes
        /// the collection, so that the struct is the buffer's only holder.
        package var emptyValues: [String: String] = [:]
        /// Whether a stored property's written start calls `#anyOf`. Swift evaluates that start in every initializer of
        /// the struct, the loading one too, so the machine gives it a value to choose.
        package var defaultsChoose = false
        /// The struct has generic parameters, where Swift allows no static stored property.
        package var isGeneric = false
        /// The `@Action` methods by Swift name.
        package var actions: [String: Method]
        /// The process function and the continuations the parser resolved for both backends.
        package var process: Process?
        /// The Swift name of each `@Invariant` and `@Reachable` property the machine checks by reading it, by formal name.
        /// A claim missing here keeps its generated evaluation.
        package var invariants: [String: String] = [:]
        package var reachable: [String: String] = [:]
        /// The Swift name of each `@Invariant`, `@Reachable` and `@Temporal` claim, by formal name, whether or not the
        /// machine reads the claim from the struct. `#check` selects claims and names them in its report by it.
        package var claimSwiftNames: [String: String] = [:]
        /// The argument label of each parameter of each `@Temporal` method, `nil` for `_`, by formal name. A `@Temporal`
        /// property has no entry.
        package var temporalLabels: [String: [String?]] = [:]
        /// The Swift name of each `@Constraint` and `@Assumption` property in source order: the machine conjoins them in
        /// this order, as the compiled predicate does.
        package var constraints: [String] = []
        package var assumptions: [String] = []
        /// The Swift name of each `@ActionConstraint` method in source order: the checker calls each on the state before
        /// a step with the state after it, and follows the step only when all return true.
        package var actionConstraints: [String] = []
        /// The name of each `@Constraint` property and each `@ActionConstraint` method, in source order, for the check
        /// report. Kept even when the machine evaluates them from the compiled program.
        package var stateConstraintNames: [String] = []
        package var actionConstraintNames: [String] = []
        /// The Swift name of each `@StateView` property, by formal name.
        package var views: [String: String] = [:]
        /// The Swift name of each @Fairness property, by formal name.
        package var fairnessGroups: [String: String] = [:]

        package struct Process: Sendable {
            /// The static process function and the argument label of its process identifier, `nil` for `_` or no parameter.
            package var name: String
            package var hasParameter: Bool
            package var label: String?
            /// The name of the methods of the author's struct for the values of the process identifier, written as
            /// `@In(values)` on the parameter of a family's process function.
            package var memberDomain: String?
            /// The turns in the order the macro numbers their twins: the process function's own turns, then the turns
            /// inside each procedure.
            package var turns: [ProcessTurn]
            /// For each turn that takes a value an earlier turn returned, by turn name: one entry per parameter of the
            /// author's method, the field that holds the value, or nil for a parameter the machine fills itself.
            /// The parser reads this from the program it lowers; the syntax alone does not say where a value waits.
            package var handed: [String: [HandedValue?]] = [:]
            /// Where each step result leads, by the formal name of the step. Resolved by ProcessFlow.
            package var destinations: [String: TurnDestinations] = [:]
            /// Where the calls stand at each turn inside a procedure. Nil for a process without procedures.
            package var procedures: ProcedureCalls?
            var checked: SwiftTLACheckedModel.Model.Process?
        }
    }

    /// One turn of a process function: an awaited synchronous method of the author's struct.
    package struct ProcessTurn: Sendable {
        /// The author's method.
        package var name: String
        package var result: ProcessTurnKind
        /// The formal name of the turn's action: the step's label, or `procedure.<name>.<label>` inside a procedure.
        package var action: String
        /// The argument label of each parameter of the author's method, `nil` for `_`.
        package var labels: [String?]
        var payload: String?
    }

    /// The destinations of a turn, from the same continuations as the formal step. Nil means the process returned.
    package struct TurnDestinations: Sendable {
        package var completed: String?
        package var onTrue: String?
        package var onFalse: String?
        package var onNil: String?
    }

    /// The calls of a process with procedures. Each procedure is awaited at one place and each step too, so the turn a
    /// process stands at says which calls it is inside, and what each frame and parameter slot holds.
    package struct ProcedureCalls: Sendable {
        /// Each parameter slot, by the name of its state variable, with the value it holds outside every call.
        package var initialSlots: [String: ProcedureValue]
        /// For each turn inside a procedure, by the formal name of its action.
        package var contexts: [String: ProcedureContext]
    }

    /// Where a process stands in its calls while it waits at one turn inside a procedure.
    package struct ProcedureContext: Sendable {
        /// The frames of the calls, the newest first.
        package var frames: [ProcedureFrame]
        /// What each parameter slot holds.
        package var slots: [String: ProcedureValue]
        /// What the turn passes to each parameter of the author's method.
        package var arguments: [ProcedureValue]
    }

    /// The frame a call pushes: the procedure, where it returns to, and the slots before the call.
    package struct ProcedureFrame: Sendable {
        /// The formal name of the called procedure.
        package var procedure: String
        /// The formal name of the action of the step the call returns to, or nil when it returns to the end.
        package var returnAction: String?
        package var slots: [String: ProcedureValue]
    }

    /// A value a procedure call passes: the process identifier, or a literal.
    package enum ProcedureValue: Sendable, Equatable {
        case process
        case int(Int)
        case bool(Bool)
        case string(String)
    }

    /// Where a value waits between the turn that returns it and the turn that takes it: a state field the returning
    /// turn read, or this process's entry of one.
    package struct HandedValue: Sendable, Equatable {
        /// The Swift name of the field.
        package var field: String
        /// The field holds one entry for each process, keyed by the process identifier.
        package var indexed: Bool
    }

    /// What an awaited turn hands back to the process function.
    package enum ProcessTurnKind: Sendable {
        case unit, boolean, progressUnit, progressBoolean
        /// A value bound with `let` and passed to the next turn.
        case value
        /// An optional unwrapped with `while let`: only whether it holds a value decides the next turn.
        case optionalValue
        /// A `Bool?` unwrapped with `while let` and tested at once: all three values decide the next turn.
        case optionalBoolean
        /// A `Progress` whose completed value is bound with `let` and passed to the next turn.
        case progressValue
    }

    package init(typeName: String) {
        self.typeName = typeName
    }
}

/// The emitter's one input: the compiled program and the surface the parse read from the Swift source.
package final class MacroCompilation: Sendable {
    package let program: IRProgram
    package let surface: GeneratedSurface
    /// Whether the machine can run as a member of a system: a struct model of `@Action` methods, a `@Process`, both, or
    /// neither (the own part of a model whose only own steps are `@Outputs` methods),
    /// with or without a Configuration. Its snapshot holds nothing outside State but the requests of its last step and, for a
    /// model with a process, where the process stands: the system keeps that as it is.
    /// The process's turns are the member's inside steps.
    package var isSystemMember: Bool {
        guard namespace, !isParameterlessRefinementTarget else { return false }
        let state = Set(api.variables.map(\.id))
        let hasProcess = surface.authoredStruct?.process != nil
        return program.layout.variables.allSatisfy { variable in
            state.contains(variable.id) || hasProcess
                || (variable.declaration.origin == .compiler && variable.declaration.name == TransitionEffectCall.root)
        }
    }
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
        var ids = program.behavior.constraint?.enabledActions ?? []
        for action in api.actions {
            ids.formUnion(program.behavior.enabledActionDependencies[action.compiledAction] ?? [])
        }
        for invariant in program.behavior.invariants + program.behavior.reachabilityProperties {
            ids.formUnion(invariant.predicate.enabledActions)
        }
        for predicate in program.behavior.temporalProperties.flatMap({ $0.expression.predicates }) {
            ids.formUnion(predicate.enabledActions)
        }
        for mapping in program.refinements.flatMap({ $0.variableMappings }) {
            ids.formUnion(mapping.query.enabledActions)
        }
        for mapping in program.generatedRefinements.flatMap({ $0.parameters + $0.state }) {
            ids.formUnion(mapping.value.enabledActions)
        }
        for condition in program.behavior.fairness {
            ids.formUnion(condition.enabledActions)
        }
        return ids
    }

    package init(program: IRProgram, surface: GeneratedSurface) throws {
        self.program = program
        self.surface = surface
        api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions,
            authoredActionNames: surface.authoredActionNames, payloadLabels: surface.payloadLabels)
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
                || (declaration.origin == .programCounter && authored.process != nil)
                || (declaration.origin == .compiler && authored.process?.checked?.plan?.locals.contains {
                    $0.storageName == declaration.name
                } == true)
                || isProcedureVariable(variable, program: program, calls: authored.process?.procedures) { continue }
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
        _ variable: CompiledVariableLayout, program: IRProgram, calls: GeneratedSurface.ProcedureCalls?
    ) -> Bool {
        guard let calls else { return false }
        switch variable.declaration.origin {
        case .procedureStack:
            var type = program.variableTypes[variable.id]
            if case .dictionary(_, let value)? = type { type = value }
            guard case .array(let frame)? = type, let fields = frame.recordFields else { return false }
            let names = fields.map(\.name)
            return Set(names) == Set([CompilerControlSymbol.procedure.rawValue, CompilerControlSymbol.programCounter.rawValue])
                .union(calls.initialSlots.keys) && names.count == Set(names).count
        case .compiler:
            return calls.initialSlots[variable.declaration.name] != nil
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
                guard visitedRecords.insert(type).inserted, let authoredFields = surface.authoredRecordFields[type] else { return }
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
        for record in surface.authoredRecordFields.keys { walk(record, .nominal("")) }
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
            guard !surface.customEqualityTypes.contains(type), surface.authoredRecordFields[type] != nil else { return false }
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
        hasPublicActionDeclarations || (namespace && authoredHeader?.actions != nil && !api.actions.isEmpty)
    }
    var hasPublicActionDeclarations: Bool { surface.hasPublicActionDeclarations }
    var publicActionArguments: [String: String] { surface.publicActionArguments }
    package var isParameterlessRefinementTarget: Bool { surface.isParameterlessRefinementTarget }
    /// Every record the model declares is stored as the author's own struct.
    var authoredStorageRecords: Set<CompiledValueType> { Set(surface.authoredRecordFields.keys) }
    var authoredRecordFields: [CompiledValueType: [String: AuthoredSwiftType]] { surface.authoredRecordFields }
    var sourceSetIdentities: Set<String> { surface.sourceSetIdentities }
    var sharedTypeNames: Set<String> { surface.sharedTypeNames }
    var constrainedConfigurationFields: Set<String> { surface.constrainedConfigurationFields }
    var authoredConfigurationTypes: [String: AuthoredSwiftType] { surface.authoredConfigurationTypes }
    var authoredHeader: SpecTypeHeader? { surface.authoredHeader }
    var effectsType: String? { surface.effectsType }
    var typeName: String { surface.typeName }
    var namespace: Bool { surface.namespace }
    var machineTypeName: String {
        namespace && hasMachine ? typeName + "." + machineName : typeName
    }
    /// Whether the model has a machine: state, steps or outputs. A model with none is a stateless assumption module.
    package var hasMachine: Bool {
        !(program.layout.variables.isEmpty && program.behavior.actions.isEmpty) || effectsType != nil
    }
    /// The own part of a model with members runs inside the model's `Machine`.
    var machineName: String {
        surface.isOwnPart ? SwiftBackend.ownMachineName : "Machine"
    }

    /// The same model as the own part of a model with members (`isOwnPart`).
    package func ownPart() throws -> MacroCompilation {
        var surface = surface
        surface.isOwnPart = true
        return try MacroCompilation(program: program, surface: surface)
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

    /// The TLA+ name the compiler gave each State field whose name differs from its Swift name, such as `Init__2` for
    /// a field `Init`. The State macro writes these into `fieldIdentities`, so the export and the State agree.
    package var authoredStateFormalNames: [(field: String, formal: String)] {
        api.variables.compactMap { field in
            let formal = program.layout.variables[field.id.ordinal].formalName
            return formal == field.argumentLabel ? nil : (field: field.argumentLabel, formal: formal)
        }
    }

    package var authoredConfigurationIdentityFields: [String] {
        program.layout.parameters.compactMap { parameter in
            guard let type = program.bindingTypes[parameter.binder], program.enums.hasAliasedCases(type) else { return nil }
            return parameter.reference.name
        }
    }

    package var terminalActionName: String? {
        api.actions.first { program[$0.compiledAction].isTermination }?.swiftIdentifier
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
    static func hostTypeAlias(_ name: String, registered: String?) -> String? {
        guard name != registered else { return nil }
        return registered ?? "Machine." + name
    }

    package static func members(for compilation: MacroCompilation) throws -> [DeclSyntax] {
        // Emission also parses generated declarations. A caller on a cooperative worker
        // can have less stack than the parser needs for a nested action.
        try AuthoredSwiftSource.withCompilerStack { try emitMembers(for: compilation) }
    }

    private static func emitMembers(for compilation: MacroCompilation) throws -> [DeclSyntax] {
        var emitter = SwiftEmitter(model: compilation)
        if !compilation.hasMachine {
            return try emitter.assumptionMembers()
        }
        var members = try emitter.machineMembers()
        if compilation.isParameterlessRefinementTarget { members += try emitter.parameterlessRefinementTarget() }
        var declarations: [DeclSyntax] = []
        guard compilation.namespace else { return members + declarations }
        let machineConformance = compilation.api.actions.isEmpty
            ? "SwiftTLA.GeneratedModelMachine" : "SwiftTLA.PublicDispatchMachine"
        let owner = compilation.typeName
        var aliases: [DeclSyntax] = []
        if let header = compilation.authoredHeader {
            for name in [header.state, header.actions, header.configuration].compactMap({ $0 }) {
                aliases.append("public typealias \(raw: name) = \(raw: owner).\(raw: name)")
            }
        }
        let header = compilation.authoredHeader
        for (role, registered) in [("State", header?.state), ("Action", header?.actions)] {
            if let target = hostTypeAlias(role, registered: registered) {
                declarations.append("public typealias \(raw: role) = \(raw: target)")
            }
        }
        if header?.configuration == nil && !compilation.program.layout.parameters.isEmpty {
            declarations.append("public typealias Configuration = \(raw: compilation.machineName).Configuration")
        }
        if let effects = compilation.effectsType {
            declarations.append("public typealias Effects = \(raw: effects).Declaration")
            aliases.append("public typealias Effects = \(raw: owner).Effects")
        }
        var conformance = compilation.isParameterlessRefinementTarget ? "SwiftTLA.ParameterlessGeneratedModel, \(machineConformance)" :
            (compilation.program.layout.parameters.isEmpty ? machineConformance : "SwiftTLA.ConfiguredGeneratedModel, \(machineConformance)")
        if !compilation.api.actions.isEmpty {
            conformance += compilation.program.layout.parameters.isEmpty
                ? ", SwiftTLA.UnconfiguredActorMachine" : ", SwiftTLA.ConfiguredActorMachine"
        }
        if compilation.supportsPublicActions { conformance += ", SwiftTLA._PublicActionChecking" }
        if compilation.isSystemMember {
            conformance += compilation.program.layout.parameters.isEmpty
                ? ", SwiftTLA.UnconfiguredSystemMemberMachine" : ", SwiftTLA.SystemMemberMachine"
        }
        let machine = try StructDeclSyntax("public struct \(raw: compilation.machineName): \(raw: conformance)") {
            for alias in aliases { alias }
            for member in members { member }
        }
        if compilation.hasPublicActionDeclarations {
            declarations.append("typealias Expect = \(raw: compilation.machineName).Expect")
        }
        return [DeclSyntax(machine)] + declarations
    }
}
