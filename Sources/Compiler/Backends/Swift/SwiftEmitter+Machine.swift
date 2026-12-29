import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name

extension SwiftEmitter {
    var hasRandomSubsetInitializer: Bool {
        program.behavior.initializations.contains { initialization in
            guard case .memberOf(let expression) = initialization.initialization else { return false }
            if case .randomSubset = expression.computation.operation { return true }
            return false
        }
    }

    private var hasReplies: Bool {
        model.surface.authoredStruct?.actions.values.contains(where: { $0.resultType != nil }) == true
    }

    func returnsValue(_ name: String) -> Bool {
        model.surface.authoredStruct?.actions[name]?.resultType != nil
    }

    private var checksArrivalEvaluation: Bool {
        !program.behavior.actions.isEmpty && (!program.behavior.constraints.isEmpty
            || !program.behavior.actionConstraints.isEmpty || !program.behavior.invariants.isEmpty)
    }

    private mutating func machineStateDeclarations(
        configurationParameters: String, configurationArguments: String
    ) throws -> [DeclSyntax] {
        let api = model.api
        let appendedParameters = configurationParameters.isEmpty ? "" : ", \(configurationParameters)"
        let appendedArguments = configurationArguments.isEmpty ? "" : ", \(configurationArguments)"
        var declarations: [DeclSyntax] = []
        declarations += try configurationDeclarations()
        declarations += try propertyIdentityDeclarations()
        declarations += try validationDeclarations()
        let hiddenVariables = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
        let storage = try refinementStorage(parameters: appendedParameters, arguments: appendedArguments)
        let fields = try hiddenVariables.map {
            let type = $0.declaration.name == TransitionEffectCall.root
                ? "[SwiftTLA.TransitionEffectObservation]" : try swiftType(program.variableTypes[$0.id]!)
            return "let \(variable($0.id)): \(type)"
        }.joined(separator: "\n")
        let arrivalEvaluation = if checksArrivalEvaluation {
            """
            public func _checkArrivalEvaluation() throws {
                try visitOutcomes(for: nil) { _ in true }
            }
            """
        } else { "" }
        let configurationComparison: String
        if program.layout.parameters.isEmpty {
            configurationComparison = "true"
        } else if !projectsConfiguration {
            configurationComparison = "configuration == other.configuration"
        } else {
            configurationComparison = """
            guard let left = try? configuration.formalParameters(),
                  let right = try? other.configuration.formalParameters() else { return false }
            return left == right
            """
        }
        var machineDeclarations = try nativeDeclarations("""
        \(arrivalEvaluation)
        public struct Snapshot: Hashable, Sendable {
            public let state: State
            \(fields)\(storage.map { "\n" + $0.snapshot } ?? "")
            \(queries.snapshot)
        }
        private var _execution: Snapshot
        """)
        guard let snapshotIndex = machineDeclarations.firstIndex(where: {
            $0.as(StructDeclSyntax.self)?.name.text == "Snapshot"
        }) else { throw unsupported("missing snapshot declaration") }
        var snapshotDeclarations = [machineDeclarations[snapshotIndex]]
        try addStructuralIdentity(to: &snapshotDeclarations, fields: hiddenVariables.map {
            (name: variable($0.id), type: program.variableTypes[$0.id]!)
        }, includingPublicState: true)
        machineDeclarations[snapshotIndex] = snapshotDeclarations[0]
        declarations += machineDeclarations
        declarations += try nativeDeclarations("""
        private init(execution: Snapshot\(appendedParameters)) {
            _execution = execution
            \(program.layout.parameters.isEmpty ? "" : "self.configuration = configuration")
        }
        """)
        if let storage { declarations += try nativeDeclarations(storage.factory) }
        if hiddenVariables.isEmpty {
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            public static func _machineForRefinement(_ state: State\(appendedParameters)) -> Self {
                Self(execution: Snapshot(state: state)\(appendedArguments))
            }
            """)
        }
        declarations += try nativeDeclarations("""
        public func describeForReport(_ snapshot: Snapshot) -> \(nativeStringType) { snapshot.state._nativeReportFields }
        public func describeFieldsForReport(_ snapshot: Snapshot) -> [(name: \(nativeStringType), value: \(nativeStringType))] {
            snapshot.state._nativeReportFieldList
        }
        @_documentation(visibility: internal)
        public func _recordedConfiguration() throws -> SwiftTLA.TLAStateProjection? {
            \(program.layout.parameters.isEmpty ? "return try SwiftTLA._nativeFormalProjection([])"
                : "return try configuration.formalParameters()")
        }
        public func hasSameConfiguration(as other: Self) -> \(nativeBoolType) {
            \(configurationComparison)
        }
        """)
        let stateFields = try api.variables.map { variable in
            "public let \(variable.swiftIdentifier): \(try swiftType(program.variableTypes[variable.id]!))"
        }.joined(separator: "\n")
        let stateParameters = try api.variables.map { variable in
            "\(variable.swiftIdentifier) _value\(variable.id.ordinal): \(try swiftType(program.variableTypes[variable.id]!))"
        }.joined(separator: ", ")
        let stateAssignments = api.variables.map { "self.\($0.swiftIdentifier) = _value\($0.id.ordinal)" }.joined(separator: "\n")
        let stateDisplayNames = api.variables.map { variable in
            let declaration = program.layout.variables[variable.id.ordinal]
            return "\\State.\(variable.swiftIdentifier): \(String(reflecting: declaration.displayLabel ?? declaration.declaration.name))"
        }.joined(separator: ",\n")
        let stateFormalNames = api.variables.map { variable in
            let declaration = program.layout.variables[variable.id.ordinal]
            return "\\State.\(variable.swiftIdentifier): .init(swiftName: \(String(reflecting: variable.swiftIdentifier)), formalName: \(String(reflecting: declaration.formalName)))"
        }.joined(separator: ",\n")
        var stateDeclarations = try nativeDeclarations("""
        public struct State: Hashable, GeneratedModelFields {
            \(stateFields)
            public static var displayNames: [PartialKeyPath<State>: \(nativeStringType)] {
                [\(stateDisplayNames.isEmpty ? ":" : stateDisplayNames)]
            }
            public static var fieldIdentities: [PartialKeyPath<State>: GeneratedModelFieldIdentity] {
                [\(stateFormalNames.isEmpty ? ":" : stateFormalNames)]
            }
            public init(\(stateParameters)) {
                \(stateAssignments)
            }
        }
        public var state: State { _execution.state }
        public var snapshot: Snapshot { _execution }
        """)
        if let state = model.authoredHeader?.state {
            if state != "State" { declarations += try nativeDeclarations("public typealias State = \(state)") }
            declarations += stateDeclarations.dropFirst()
        } else {
            try addStructuralIdentity(to: &stateDeclarations, fields: api.variables.map {
                (name: $0.swiftIdentifier, type: program.variableTypes[$0.id]!)
            })
            declarations += stateDeclarations
        }
        return declarations
    }

    mutating func machineMembers() throws -> [DeclSyntax] {
        var domains: [DeclSyntax] = []
        let members = try machineMembers(domains: &domains)
        return members + domains
    }

    mutating func machineMembers(domains: inout [DeclSyntax]) throws -> [DeclSyntax] {
        try verifyAuthoredRecordFields()
        var declarations = try machineBody(domains: &domains)
        let invariantQueries = queries.machine
        if !invariantQueries.isEmpty { declarations += try nativeDeclarations(invariantQueries) }
        declarations += actorMembers()
        declarations += try controlDeclarations()
        declarations += try valueTypeDeclarations()
        if model.isSystemMember {
            declarations += try systemMemberDeclarations()
            declarations += try processReceivingDeclarations()
        } else {
            declarations += try nativeDeclarations("public typealias SystemModel = \(model.typeName)")
        }
        domains += try finiteDomainDeclarations()
        declarations += try sharedHelperDeclarations()
        domains += try ownerWriterDeclarations()
        return declarations
    }

    private func controlDeclarations() throws -> [DeclSyntax] {
        var declarations: [DeclSyntax] = []
        if !program.layout.controlLocations.isEmpty {
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            public enum _ControlLocation: \(nativeIntType), Hashable, Sendable {
                \(program.layout.controlLocations.map { "case location\($0.id.ordinal) = \($0.id.ordinal)" }.joined(separator: "\n"))
            }
            """)
        }
        return declarations
    }

    /// The holder owns its process positions and saved locals. Dispatch a bound
    /// turn against that same value, including any calls through member accessors.
    mutating func ownerTurnDeclarations() throws -> [DeclSyntax] {
        try verifyAuthoredRecordFields()
        var declarations = try controlDeclarations()
        declarations += try valueTypeDeclarations()
        if let positions = try authoredProcessDeclarations() {
            declarations += try nativeDeclarations(positions)
        }
        declarations += try processReceivingDeclarations()
        let fields = keptDeclarations()
        if !fields.isEmpty { declarations += try nativeDeclarations(fields) }
        let turns = try checkedMemberTurns()
        if !turns.isEmpty {
            let turn = try authoredTurnSource()
            guard turn.complete else { throw unsupported("a process turn without a held call") }
            declarations += try nativeDeclarations(turn.source)
            let family = try familyTurnSource()
            if !family.isEmpty { declarations += try nativeDeclarations(family) }
            declarations += try nativeDeclarations(heldTurnSource(turns: turns.count))
        }
        if !program.behavior.fairness.isEmpty {
            let configured = !program.layout.parameters.isEmpty
            declarations += try fairnessDeclarations(program.behavior.fairness,
                methodName: "_ownerConditions", suffix: "Owner",
                configurationParameters: configured ? ", configuration: \(SwiftBackend.systemSpecificationName).Configuration" : "",
                arguments: configured ? ", configuration: configuration" : "",
                captureList: configured ? "[configuration] " : "")
        }
        declarations += try finiteDomainDeclarations()
        declarations += try sharedHelperDeclarations()
        declarations += try ownerWriterDeclarations()
        return declarations
    }

    private func checkedMemberTurns() throws -> [GeneratedMachineAPI.Action] {
        let turns = model.insideTurnActions
        guard turns.count == authoredProcesses.reduce(0, { $0 + $1.turns.count }) else {
            throw unsupported("a process turn of a system member without its action")
        }
        return turns
    }

    /// The parent projects the very same fields that storing a member writes.
    private func ownedProjection(fields: String) -> String {
        guard !model.surface.isOwnPart else { return "" }
        let projection = authoredLoad("SystemModel", arguments: ["_swiftTLALoading: state"])
        let load = program.layout.parameters.isEmpty ? """
            @_documentation(visibility: internal)
            public static func _ownedModel(_ state: State) -> SystemModel {
                \(projection)
            }
            """ : ""
        return """
            @_documentation(visibility: internal)
            public typealias _OwnedState = State
            @_documentation(visibility: internal)
            public static func _ownedState(_ machine: Self) -> State { machine.state }
            @_documentation(visibility: internal)
            public static func _ownedState(_ _model: SystemModel) -> State { State(\(fields)) }
            \(load)
            """
    }

    /// What a system needs to run this machine as a member: its step without the requests it made, which the system
    /// routes, its process turns, which are its inside steps, and the author's struct at its state, which the system's
    /// claims read.
    private func systemMemberDeclarations() throws -> [DeclSyntax] {
        let step: String
        // A member with a Configuration keeps it in each machine it makes.
        let configured = program.layout.parameters.isEmpty ? "" : ", configuration: configuration"
        let hidden = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
        let slot = hidden.first { $0.declaration.origin == .compiler && $0.declaration.name == TransitionEffectCall.root }
        // Every other field outside State, such as where the process stands, stays as it is.
        let noRequests = hidden.map { ", \(variable($0.id)): " + ($0.id == slot?.id ? "[]" : "_execution.\(variable($0.id))") }
            .joined()
        if slot != nil {
            step = "(Self(execution: Snapshot(state: _execution.state\(noRequests))\(configured)), "
                + "Self._effectObservations(in: _execution))"
        } else {
            step = "(self, [])"
        }
        let effects = model.effectsType ?? "SwiftTLA.NoWiredEffects"
        // A member whose struct says where its process stands stores it from the struct's `position`: the struct was
        // loaded from a machine, and a turn taken on the struct moves it. The holder's machine for the member is only a
        // template, so its own position can be stale.
        let authoredTurn = try authoredTurnSource()
        // The same applies to locals and any suspended frames (`keptFields`).
        let stored = hidden.map { field -> String in
            let unchanged = "_execution." + variable(field.id)
            let value = field.id == slot?.id ? "[]" : (heldControl(field, on: "_model") ?? unchanged)
            return ", \(variable(field.id)): \(value)"
        }.joined()
        let fields = model.api.variables.map { "\($0.argumentLabel): _model.\($0.swiftIdentifier)" }.joined(separator: ", ")
        // One inside step for each turn of the process, in the order of its turns: each candidate of the turn's action.
        let turns = try checkedMemberTurns()
        // A turn without parameters is its own one candidate: listing every candidate would enumerate the domains of
        // the model's inputs, which can be every subset of a set, to find it.
        let insideCases = turns.enumerated().map { index, action in
            action.bindings.isEmpty
                ? "case \(index + 1): return try _visitSystemTurn(of: .\(action.swiftIdentifier), for: selected, visit)"
                : "case \(index + 1): return try _visitSystemTurn(for: selected, visit) "
                    + "{ if case .\(action.swiftIdentifier) = $0 { true } else { false } }"
        }
        let held = try heldStored().map {
            guard turns.isEmpty || authoredTurn.complete else {
                throw unsupported("a process turn without a held call")
            }
            return heldSource(fields: fields, stored: $0, turns: turns.count)
        } ?? ""
        let inside = turns.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public static var _systemInsideStepCount: SwiftTLA.TLAValue.IntegerLiteralType { \(turns.count) }
            @_documentation(visibility: internal)
            public func _visitSystemInside(_ number: SwiftTLA.TLAValue.IntegerLiteralType, for selected: Action?,
                                             _ visit: (SwiftTLA.MachineOutcome<Self>) throws -> \(nativeBoolType)) throws {
                switch number {
                \(insideCases.joined(separator: "\n"))
                default: return
                }
            }
            """
        // A model holding this one as `@Linked` sends it an action through `$member.send(_:)`, which names the action
        // the way a wire's delivery does.
        let formalBody = inputGuard.isEmpty ? "try _formalCall(for: action)"
            : inputGuard + "return try _formalCall(for: action)"
        let formalCall = model.supportsPublicActions ? """
            @_documentation(visibility: internal)
            public static func _systemFormalCall(for action: Action) throws -> SwiftTLA.FormalActionCall {
                \(formalBody)
            }
            """ : ""
        let inputs = model.inputActions.sorted {
            program[$0.action.compiledAction].declaration.name < program[$1.action.compiledAction].declaration.name
        }.map { entry, method in
            let action = program[entry.compiledAction]
            let name = method.name
            return "\(String(reflecting: name)): \(String(reflecting: action.renderedName))"
        }
        return try nativeDeclarations("""
        public typealias SystemModel = \(model.typeName)
        public typealias SystemEffects = \(effects)
        @_documentation(visibility: internal)
        public static var _inputNames: [\(nativeStringType): \(nativeStringType)] { [\(inputs.isEmpty ? ":" : inputs.joined(separator: ", "))] }
        \(embeddedPositionDeclaration())
        \(embeddedLocalDeclaration())
        \(ownedProjection(fields: fields))
        \(reductionStateBindings(configuration: configured, canRestore: hidden.allSatisfy { $0.id == slot?.id }, emptyEffects: noRequests))
        \(formalCall)
        \(try systemActionsSource())
        @_documentation(visibility: internal)
        public func _systemStep() throws -> (member: Self, requests: [SwiftTLA.TransitionEffectObservation]) {
            \(step)
        }
        \(inside)
        \(try systemTakeInPlaceSource(hidden: hidden, slot: slot?.id, configured: configured))
        \(authoredTurn.source)
        \(try familyTurnSource())
        @_documentation(visibility: internal)
        public func _systemModel() throws -> \(model.typeName) {
            try Self._authoredModel(_execution\(configured))
        }
        @_documentation(visibility: internal)
        public func _systemStored(_ _model: \(model.typeName)) throws -> Self {
            Self(execution: Snapshot(state: State(\(fields))\(stored))\(configured))
        }
        \(held)
        """)
    }

    /// The gate proves whether this machine may elide its sole position. If the
    /// counter is stored, always export its current value, including at a self-loop.
    func embeddedPositionDeclaration(named name: String = "_embeddedPosition") -> String {
        guard authoredProcesses.count == 1, let process = authoredProcesses.first else { return "" }
        let constant: String
        if counter(of: 0) != nil {
            constant = "nil"
        } else {
            guard process.plan?.canOmitPosition == true, process.plan?.entry == 0,
                  process.positions.cases.count == 2, let step = process.positions.cases.first else { return "" }
            constant = String(reflecting: step.text)
        }
        return """
        @_documentation(visibility: internal)
        public static var \(name): (field: \(nativeStringType), constant: \(nativeStringType)?)? {
            ("position", \(constant))
        }
        """
    }

    /// The checked lowering stores a range counter directly, and a suspended
    /// return as a zero-or-one sequence (including an optional return).
    static func embeddedLocals(_ process: Model.Process?) -> String? {
        guard let plan = process?.plan, !plan.locals.isEmpty else { return nil }
        let entries = plan.locals.map { local in
            "\(String(reflecting: local.storageName)): \(local.start == nil)"
        }
        return "[\(entries.joined(separator: ", "))]"
    }

    func embeddedLocalDeclaration(named name: String = "_embeddedLocals") -> String {
        guard authoredProcesses.count == 1, let locals = Self.embeddedLocals(authoredProcesses.first) else { return "" }
        return """
        @_documentation(visibility: internal)
        public static var \(name): [\(nativeStringType): \(nativeBoolType)] {
            \(locals)
        }
        """
    }

    /// The model's actions, as a model holding it names them (`SystemMemberMachine.SystemActions`): a `SystemAction`
    /// for each action without arguments, and for each action with arguments a call type with the action's own labels
    /// and types, which a model holding the model lifts into its own `Action`.
    private func systemActionsSource() throws -> String {
        let actions = try model.inputActions.map { operation, _ in
            let fields = try operation.bindings.filter(\.isPublic).map { binding in
                (binding.swiftIdentifier, try swiftType(program.bindingTypes[binding.binder]!))
            }
            return PublicInput(name: operation.swiftIdentifier, fields: fields)
        }
        return Self.systemActionsSource(actions)
    }

    struct PublicInput {
        let name: String
        let fields: [(label: String, type: String)]

        var declaration: String {
            let payload = fields.map { "\($0.label): \($0.type)" }.joined(separator: ", ")
            return "case " + name + (fields.isEmpty ? "" : "(\(payload))")
        }
    }

    static func systemActionsSource(_ actions: [PublicInput]) -> String {
        var entries: [String] = [], names: [String] = [], calls: [String] = []
        for action in actions {
            let name = action.name
            let fields = action.fields
            guard !fields.isEmpty else {
                entries.append("public var \(name): SwiftTLA.SystemAction<Action> { .init(Action.\(name)) }")
                continue
            }
            let call = "_SystemCall_" + name.replacingOccurrences(of: "`", with: "")
            var parameters: [String] = [], arguments: [String] = []
            for (position, field) in fields.enumerated() {
                parameters.append("\(field.label) _a\(position): \(field.type)")
                let prefix = field.label == "_" ? "" : Name.unescaped(field.label) + ": "
                arguments.append("\(prefix)_a\(position)")
            }
            entries.append("""
            public var \(name): \(call)<Action> {
                .init(_lift: SwiftTLA.SystemLift(matching: { if case .\(name) = $0 { true } else { false } }))
            }
            """)
            names.append("public static var \(name): Self { Self() }")
            calls.append("""
            /// `\(name)` with its arguments, as the action of a model that holds this one.
            public struct \(call)<Result>: SwiftTLA.SystemActionCall {
                public let _lift: SwiftTLA.SystemLift<Action, Result>
                public func callAsFunction(\(parameters.joined(separator: ", "))) -> Result {
                    _lift.wrap(Action.\(name)(\(arguments.joined(separator: ", "))))
                }
                public func _lifted<Outer>(_ wrap: @escaping @Sendable (Result) -> Outer,
                                           _ unwrap: @escaping @Sendable (Outer) -> Result?) -> \(call)<Outer> {
                    .init(_lift: _lift.lifted(wrap, unwrap))
                }
            }
            """)
        }
        return """
        /// The model's actions, as a model holding it names them.
        @dynamicMemberLookup
        public struct SystemActions: Sendable {
            public init() {}
            \(entries.joined(separator: "\n"))
            public subscript(dynamicMember _: SwiftTLA.TLAValue.StringLiteralType) -> SwiftTLA.SystemNoAction { SwiftTLA.SystemNoAction() }
            \(names.joined(separator: "\n"))
        }
        \(calls.joined(separator: "\n"))
        """
    }

    /// A caller's request for each action that answers, on the model's struct, whether or not the model has members:
    /// the action of its `Machine`, which for a model with members is the own action under its own name.
    func linkedRequestMembers() throws -> [String] {
        try model.inputActions.compactMap { api, method -> String? in
            guard returnsValue(method.name) else { return nil }
            let bindings = api.bindings.filter(\.isPublic)
            let parameters = try bindings.enumerated().map { position, binding in
                let type = try swiftType(bindingType(binding.binder))
                let label = method.labels[position].map { "`\($0)`" } ?? "_"
                return "\(label) _a\(position): \(type)"
            }
            let arguments = bindings.enumerated().map { "\($1.argumentPrefix)_a\($0)" }
            let action = ".\(api.swiftIdentifier)" + (arguments.isEmpty ? "" : "(" + arguments.joined(separator: ", ") + ")")
            let request = model.surface.isOwnPart
                ? ".`\(WiredSystemSyntax.inputCaseName(method.name))`(\(model.inputActionType)\(action))" : action
            return """
                public static func _LinkedRequest_\(method.name)(\(parameters.joined(separator: ", "))) -> Machine.Action {
                    \(request)
                }
                """
        }
    }

    private var inputGuard: String {
        model.inputActions.count == model.api.actions.count ? ""
            : "guard Self._isInput(action) else { throw SwiftTLA.GeneratedMachineError.noMatchingSuccessor(reason: "
                + "\"\\(action) is a step inside the model, not an input\") }\n"
    }

    /// The checker can step every action. Only an authored input can cross an application or linked boundary.
    private var inputAdmission: String {
        guard !inputGuard.isEmpty else { return "" }
        let cases = model.inputActions.map { "case .\($0.action.swiftIdentifier): return true" }
        let match = cases.isEmpty ? "false" : "switch action {\n" + cases.joined(separator: "\n") + "\ndefault: return false\n}"
        return """
        @_documentation(visibility: internal)
        public static func _isInput(_ action: Action) -> \(nativeBoolType) {
            \(match)
        }
        @_documentation(visibility: internal)
        public func _acceptsArguments(_ action: Action) throws -> \(nativeBoolType) {
            guard Self._isInput(action) else { return false }
            return try actionCandidates().contains(action)
        }
        """ + "\n"
    }

    private func actionLocations() throws -> [DeclSyntax] {
        var declarations: [DeclSyntax] = []
        let sites = model.surface.actionLocations.sorted { $0.key < $1.key }
        if !sites.isEmpty {
            let entries = sites.map { "\(String(reflecting: $0.key)): \($0.value)" }.joined(separator: ",\n")
            declarations += try nativeDeclarations("""
            public static var _actionLocations: [SwiftTLA.TLAValue.StringLiteralType: SwiftTLA.AuthoredBranchLocation] {
                [\(entries)]
            }
            """)
        }
        return declarations
    }

    mutating func ownerDeclarations(for system: WiredSystemSyntax.System) throws -> [DeclSyntax] {
        var declarations = try valueStepMembers(holder: system)
        if model.authoredHeader?.actions == nil { declarations += try actionDeclarations() }
        if let effects = model.effectsType {
            declarations += try nativeDeclarations("public typealias Effects = \(effects).Declaration")
        }
        declarations += try nativeDeclarations("""
        public typealias SystemEffects = \(model.effectsType ?? "SwiftTLA.NoWiredEffects")
        \(try systemActionsSource())
        """)
        declarations += try actionLocations()
        _ = try formalProjectionDeclarations(domains: &declarations)
        if !model.api.actions.isEmpty {
            _ = try dispatchDeclarations(configurationArguments: "", domains: &declarations)
        }
        return declarations
    }

    private mutating func machineBody(domains: inout [DeclSyntax]) throws -> [DeclSyntax] {
        let configurationParameters = machineParameters
        let configurationArguments = machineArguments
        let appendedParameters = configurationParameters.isEmpty ? "" : ", \(configurationParameters)"
        let appendedArguments = configurationArguments.isEmpty ? "" : ", \(configurationArguments)"
        var declarations = try machineStateDeclarations(configurationParameters: configurationParameters,
            configurationArguments: configurationArguments)
        declarations += try formalProjectionDeclarations(domains: &domains)
        declarations += try actionDeclarations()
        declarations += try actionLocations()
        declarations += try branchLocationDeclarations()
        declarations += try initialDeclarations(parameters: configurationParameters, arguments: configurationArguments)
        let emitted = emittedActions
        if !emitted.isEmpty {
            declarations += try nativeDeclarations("""
            private struct _StopSuccessorTraversal: Error {
                let cause: (any Error)?
                init(cause: (any Error)? = nil) { self.cause = cause }
            }
            """)
        }
        // Every step calls the author's method.
        for action in emitted where authoredMethod(of: action.id) == nil {
            throw CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation,
                path: "actions.\(action.renderedName)", expected: "an @Action method or process turn for each action",
                actual: "action '\(action.renderedName)' has no method of \(model.surface.typeName) whose parameters the machine can pass",
                nextSafeAction: "Declare '\(action.renderedName)' as an @Action method or a turn of the process function, "
                    + "with one parameter for each argument.")
        }
        declarations += try enabledDeclarations(configurationParameters: appendedParameters, configurationArguments: appendedArguments)
        try appendPublicActionMembers(to: &declarations, domains: &domains, parameters: appendedParameters, arguments: appendedArguments)
        declarations += try propertyDeclarations(configurationParameters: appendedParameters)
        declarations += try refinementDeclarations()
        return declarations
    }

    private mutating func appendPublicActionMembers(
        to declarations: inout [DeclSyntax], domains: inout [DeclSyntax],
        parameters appendedParameters: String, arguments appendedArguments: String
    ) throws {
        let api = model.api
        for apiAction in api.actions {
            declarations.append(try successorFunction(program[apiAction.compiledAction], configurationParameters: appendedParameters,
                configurationArguments: appendedArguments))
        }
        if let build = try authoredModelFunction(configurationParameters: appendedParameters) { declarations += try nativeDeclarations(build) }
        if let control = try authoredProcessDeclarations() {
            if model.surface.isOwnPart { domains += try nativeDeclarations(control) } else { declarations += try nativeDeclarations(control) }
        }
        declarations += try dispatchDeclarations(configurationArguments: appendedArguments, domains: &domains)
        if !api.actions.isEmpty {
            declarations.append(DeclSyntax(stringLiteral: """
            /// Takes `action` as one step and nothing more. A `#oneOf` with several values takes one at random, as
            /// `send(_:)` does; `send(_:)` also takes the inside steps after an input.
            public mutating func step(_ action: Action) throws {
                try SwiftTLA._pickingChoices { try _step(action) }
            }
            """))
            declarations.append(DeclSyntax(stringLiteral: """
            /// Takes `action` as `step(_:)` does, with `generator` as the source of its random picks.
            public mutating func step(_ action: Action, using generator: inout some SwiftTLA._NativeRandomNumberGenerator)
                throws {
                try SwiftTLA._pickingChoices(using: &generator) { try _step(action) }
            }
            """))
            declarations.append(DeclSyntax(stringLiteral: """
            /// The step a check takes and a trace records: a step with several outcomes takes the pick of the run it
            /// is part of, and throws `ambiguousAction` in a check.
            public mutating func _step(_ action: Action) throws {
                try _applySelected(action)
            }
            """))
            declarations += try runToCompletionDeclarations()
            if model.namespace { declarations += try liveMachineDeclarations() }
            // A machine outside a model's namespace keeps a one-step `send`: no application runs it.
            if !model.namespace {
                declarations.append("public mutating func send(_ action: Action) throws { try _step(action) }")
            }
        } else if model.namespace {
            // A handler-only parent still exposes its output type to the enclosing system,
            // including Never when it only consumes replies.
            declarations += try outputDeclarations()
        }
        if let slot = program.layout.variables.first(where: { $0.declaration.name == TransitionEffectCall.root }) {
            if let effects = model.effectsType {
                declarations += try nativeDeclarations("""
                public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [SwiftTLA.TLAValue.StringLiteralType] {
                    try snapshot.\(variable(slot.id)).map(\(effects).describe)
                }
                """)
            }
            declarations += try nativeDeclarations("""
            private static func _effectObservations(in snapshot: Snapshot) -> [SwiftTLA.TransitionEffectObservation] {
                snapshot.\(variable(slot.id))
            }
            """)
        }
        if model.supportsPublicActions {
            declarations.append("public typealias Expect = SwiftTLA.PublicActionExpectation<State, Action>")
        }
    }

    /// What leaves the machine, as the model's `@Outputs` enum, and how a request becomes one.
    private func outputDeclarations() throws -> [DeclSyntax] {
        let effects = model.effectsType
        let output = effects.map { $0 + ".Declaration" } ?? "Never"
        let decode = effects.map { "try \($0)._output(_request)" } ?? "throw SwiftTLA.TransitionEffectError.invalidRequest"
        return try nativeDeclarations("""
        public typealias Output = \(output)
        @_documentation(visibility: internal)
        public static func _liveOutput(_ _request: SwiftTLA.TransitionEffectObservation) throws -> Output {
            \(decode)
        }
        """)
    }

    /// What an application runs the machine with (`SwiftTLA.LiveMachine`): `send(_:)` and `connect(_:isolation:)`
    /// come from the library, which takes the input as one step and then the turns of the process, one at a time, as
    /// the engine model `SystemScheduling` picks them. The machine says what its steps are and what leaves it: the
    /// requests of a step, as the model's `@Outputs` enum.
    private func liveMachineDeclarations() throws -> [DeclSyntax] {
        let requests = program.layout.variables.contains { $0.declaration.name == TransitionEffectCall.root }
            ? "Self._effectObservations(in: next._execution)" : "[]"
        // One inside step for each turn of each process, in the order of its turns, as a system numbers a member's.
        let turns = model.insideTurnActions
        let insideCases = turns.enumerated().map { index, action in
            "case \(index + 1): return try _liveTurnOutcomes({ if case .\(action.swiftIdentifier) = $0 { true } else { false } }, "
                + "requests: { next in \(requests) })"
        }
        // Each member of a process population takes its turns as inside steps of its own, so that the runtime's round
        // robin reaches every member. A machine with no process keeps the library's default.
        let memberCases = turns.enumerated().map { index, action in
            "case \(index + 1): return try _liveTurnOutcomesByMember({ if case .\(action.swiftIdentifier) = $0 { true } "
                + "else { false } }, requests: { next in \(requests) })"
        }
        let members = turns.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public func _liveMemberOutcomes(_ number: SwiftTLA.TLAValue.IntegerLiteralType) throws
                -> [[(machine: Self, requests: [SwiftTLA.TransitionEffectObservation])]] {
                switch number {
                \(memberCases.joined(separator: "\n"))
                default: return []
                }
            }
            """
        return try outputDeclarations() + nativeDeclarations("""
        @_documentation(visibility: internal)
        public var _liveState: State { state }
        \(inputAdmission)@_documentation(visibility: internal)
        public static var _liveInsideStepCount: SwiftTLA.TLAValue.IntegerLiteralType { \(turns.count) }
        @_documentation(visibility: internal)
        public func _liveInputOutcomes(_ action: Action) throws
            -> [(machine: Self, requests: [SwiftTLA.TransitionEffectObservation])] {
            \(inputGuard)var next = self
            try next._step(action)
            return [(machine: next, requests: \(requests))]
        }
        @_documentation(visibility: internal)
        public func _liveInsideOutcomes(_ number: SwiftTLA.TLAValue.IntegerLiteralType) throws
            -> [(machine: Self, requests: [SwiftTLA.TransitionEffectObservation])] {
            switch number {
            \(insideCases.joined(separator: "\n"))
            default: return []
            }
        }
        \(members)
        """)
    }

    func addStructuralIdentity(
        to declarations: inout [DeclSyntax], fields: [(name: String, type: CompiledValueType)] = [],
        cases: [(name: String, types: [CompiledValueType])] = [], includingPublicState: Bool = false
    ) throws {
        let identity = try structuralIdentityMembers(fields: fields, cases: cases,
            includingPublicState: includingPublicState)
        guard !identity.isEmpty else { return }
        let first = declarations.first
        guard var block = first?.as(StructDeclSyntax.self)?.memberBlock
                ?? first?.as(EnumDeclSyntax.self)?.memberBlock,
              identity.count == 2,
              identity.allSatisfy({ $0.is(FunctionDeclSyntax.self) && !$0.hasError }) else {
            let missing = identity.flatMap { $0.tokens(viewMode: .all) }
                .filter { $0.presence == .missing }.prefix(8).map { String(describing: $0.tokenKind) }
            let name = first?.as(StructDeclSyntax.self)?.name.text
                ?? first?.as(EnumDeclSyntax.self)?.name.text ?? "value"
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.\(name).identity", expected: "two complete generated equality and hashing methods",
                actual: "members=\(identity.count), missing tokens=\(missing)",
                nextSafeAction: "Report this native code generation failure.")
        }
        for member in identity {
            block.members.append(MemberBlockItemSyntax(decl: member.with(\.leadingTrivia, .newlines(1))))
        }
        if var value = first?.as(StructDeclSyntax.self) {
            value.memberBlock = block
            declarations[0] = DeclSyntax(value)
        } else if var value = first?.as(EnumDeclSyntax.self) {
            value.memberBlock = block
            declarations[0] = DeclSyntax(value)
        }
    }

    /// The snapshot compares its public state with the State's own Swift `==`.
    private func snapshotPublicFields() -> [(name: String, formal: Bool)] { [] }

    private func structuralIdentityMembers(
        fields: [(name: String, type: CompiledValueType)],
        cases: [(name: String, types: [CompiledValueType])], includingPublicState: Bool
    ) throws -> [DeclSyntax] {
        guard fields.contains(where: { program.enums.hasAliasedCases($0.type) })
                || cases.contains(where: { $0.types.contains(where: program.enums.hasAliasedCases) })
                || (includingPublicState && !snapshotPublicFields().isEmpty) else { return [] }
        let bodies = try structuralIdentityBodies(fields: fields, cases: cases,
            includingPublicState: includingPublicState)
        return IdentityMembers.members(bodies)
    }

    private func structuralIdentityBodies(
        fields: [(name: String, type: CompiledValueType)],
        cases: [(name: String, types: [CompiledValueType])], includingPublicState: Bool,
        value: CompiledValueType? = nil
    ) throws -> (equality: String, hashing: String) {
        let hasherType = "SwiftTLA._NativeMachineOperations.StateHasher"
        var types: [CompiledValueType] = []
        var indices: [CompiledValueType: Int] = [:]
        func index(_ type: CompiledValueType) -> Int {
            if let known = indices[type] { return known }
            let result = types.count
            indices[type] = result
            types.append(type)
            return result
        }
        func equal(_ type: CompiledValueType, _ lhs: String, _ rhs: String) -> String {
            program.enums.hasAliasedCases(type) ? "_identityEqual\(index(type))(\(lhs), \(rhs))" : "(\(lhs) == \(rhs))"
        }
        func hash(_ type: CompiledValueType, _ value: String, into hasher: String) -> String {
            program.enums.hasAliasedCases(type)
                ? "_identityHash\(index(type))(\(value), into: &\(hasher))" : "\(hasher).combine(\(value))"
        }
        func member(_ name: String) -> String {
            name.hasPrefix("`") ? name : "`" + name + "`"
        }
        let equality: String
        let hashing: String
        if let value {
            equality = "return " + equal(value, "lhs", "rhs")
            hashing = hash(value, "value", into: "hasher")
        } else {
            func typed(_ type: CompiledValueType) -> IdentityMembers.Comparison {
                .init(equal: { equal(type, $0, $1) }, hash: { hash(type, $0, into: "hasher") })
            }
            if cases.isEmpty {
                let publicFields = includingPublicState ? snapshotPublicFields() : []
                let state: [(path: String, comparison: IdentityMembers.Comparison)] = publicFields.isEmpty
                    ? (includingPublicState ? [("state", .swift)] : [])
                    : publicFields.map { ("state." + member($0.name), $0.formal ? .formal : .swift) }
                (equality, hashing) = IdentityMembers.structBodies(state + fields.map { (member($0.name), typed($0.type)) })
            } else {
                (equality, hashing) = IdentityMembers.enumBodies(cases.map { ($0.name, $0.types.map(typed)) })
            }
        }
        var equalityHelpers: [String] = []
        var hashHelpers: [String] = []
        var cursor = 0
        while cursor < types.count {
            let type = types[cursor]
            let equalityBody: String
            let hashBody: String
            if let members = type.recordFields {
                equalityBody = members.enumerated().map { index, member in
                    if checksDictionaryFieldProjection(type, index: index) {
                        let field = fieldName(type, index: index)
                        return "guard SwiftTLA._formalValuesEqual(lhs.\(field), rhs.\(field)) else { return false }"
                    }
                    let left = fieldRead("lhs", type: type, index: index)
                    let right = fieldRead("rhs", type: type, index: index)
                    return "guard \(equal(member.type, left, right)) else { return false }"
                }.joined(separator: "\n") + "\nreturn true"
                hashBody = members.enumerated().map { index, member in
                    if checksDictionaryFieldProjection(type, index: index) {
                        return "SwiftTLA._combineFormalHash(value.\(fieldName(type, index: index)), into: &hasher)"
                    }
                    return hash(member.type, fieldRead("value", type: type, index: index), into: "hasher")
                }.joined(separator: "\n")
            } else {
                switch type {
                // An enum with payloads is Hashable in the author's own Swift, and equal values write equal records.
                case .named(let name) where program.enums.variants[name] != nil:
                    equalityBody = "return lhs == rhs"
                    hashBody = "hasher.combine(value)"
                case .named(let name):
                    let rank = "\(model.machineTypeName).\(try enumRankName(name))"
                    equalityBody = "return \(rank)(lhs) == \(rank)(rhs)"
                    hashBody = "hasher.combine(\(rank)(value))"
                case .tuple(let elements):
                    equalityBody = elements.enumerated().map {
                        "guard \(equal($0.element, fieldRead("lhs", type: type, index: $0.offset), fieldRead("rhs", type: type, index: $0.offset))) else { return false }"
                    }.joined(separator: "\n") + "\nreturn true"
                    hashBody = elements.enumerated().map {
                        hash($0.element, fieldRead("value", type: type, index: $0.offset), into: "hasher")
                    }.joined(separator: "\n")
                case .array(let element):
                    equalityBody = "return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { pair in \(equal(element, "pair.0", "pair.1")) }"
                    hashBody = "hasher.combine(value.count); for element in value { \(hash(element, "element", into: "hasher")) }"
                case .set(let element):
                    equalityBody = """
                    guard lhs.count == rhs.count else { return false }
                    var remaining = rhs.map { $0 }
                    for a in lhs {
                        guard let index = remaining.firstIndex(where: { b in \(equal(element, "a", "b")) }) else { return false }
                        remaining.remove(at: index)
                    }
                    return true
                    """
                    hashBody = """
                    var unorderedHash = 0
                    for element in value {
                        var memberHasher = \(hasherType)()
                        \(hash(element, "element", into: "memberHasher"))
                        unorderedHash ^= memberHasher.finalize()
                    }
                    hasher.combine(value.count)
                    hasher.combine(unorderedHash)
                    """
                case .dictionary(let key, let value):
                    equalityBody = """
                    guard lhs.count == rhs.count else { return false }
                    var remaining = rhs.map { $0 }
                    for a in lhs {
                        guard let index = remaining.firstIndex(where: { b in \(equal(key, "a.key", "b.key")) && \(equal(value, "a.value", "b.value")) }) else { return false }
                        remaining.remove(at: index)
                    }
                    return true
                    """
                    hashBody = """
                    var unorderedHash = 0
                    for entry in value {
                        var memberHasher = \(hasherType)()
                        \(hash(key, "entry.key", into: "memberHasher"))
                        \(hash(value, "entry.value", into: "memberHasher"))
                        unorderedHash ^= memberHasher.finalize()
                    }
                    hasher.combine(value.count)
                    hasher.combine(unorderedHash)
                    """
                case .oneOf, .union:
                    equalityBody = "switch (lhs, rhs) {\n" + type.unionAlternatives!.enumerated().map {
                        "case (.\(unionCase(type, index: $0.offset))(let a), .\(unionCase(type, index: $0.offset))(let b)): return \(equal($0.element, "a", "b"))"
                    }.joined(separator: "\n") + "\ndefault: return false\n}"
                    hashBody = "switch value {\n" + type.unionAlternatives!.enumerated().map {
                        "case .\(unionCase(type, index: $0.offset))(let payload): hasher.combine(\($0.offset)); \(hash($0.element, "payload", into: "hasher"))"
                    }.joined(separator: "\n") + "\n}"
                default: throw unsupported("record identity")
                }
            }
            let name = try swiftType(type)
            equalityHelpers.append("""
            func _identityEqual\(cursor)(_ lhs: \(name), _ rhs: \(name)) -> \(nativeBoolType) {
                \(equalityBody)
            }
            """)
            hashHelpers.append("""
            func _identityHash\(cursor)(_ value: \(name), into hasher: inout \(hasherType)) {
                \(hashBody)
            }
            """)
            cursor += 1
        }
        // shortcut: structural set/map equality scans members; use compiler-owned collection keys if profiling shows this dominates.
        return (equality: equalityHelpers.joined(separator: "\n") + "\n" + equality,
            hashing: hashHelpers.joined(separator: "\n") + "\n" + hashing)
    }

    private func hasDistinctRecordShapes(_ union: CompiledValueType) -> Bool {
        var pending = [union]
        var shapes = Set<Set<String>>()
        while let branch = pending.popLast() {
            switch branch {
            case .oneOf(let first, let second):
                pending.append(first)
                pending.append(second)
            case .nominalRecord(_, let fields):
                guard shapes.insert(Set(fields.map(\.name))).inserted else { return false }
            default: return false
            }
        }
        return true
    }

    /// The identity of a set element or dictionary key or value of `type` is the source type itself:
    /// `_SetIdentityN` is a typealias of `swiftType(type)`, not a generated structural identity.
    func identityIsSourceType(_ type: CompiledValueType) -> Bool {
        var pending = [type]
        while let member = pending.popLast() {
            switch member {
            case .bool, .int, .string: continue
            case .tuple(let fields) where fields.count == 2
                && NativeTypeDeclarations.usesPublicTuple(member, authoredRecords: model.authoredStorageRecords):
                pending.append(contentsOf: fields)
            case .named(let name) where model.sourceSetIdentities.contains(name): continue
            case .nominalRecord(let name, _) where model.sourceSetIdentities.contains(name) &&
                (NativeTypeDeclarations.supportsPublicValueType(member) || model.authoredStorageRecords.contains(member)): continue
            case .oneOf where NativeTypeDeclarations.supportsPublicValueType(member) && hasDistinctRecordShapes(member): continue
            case .oneOf(let left, let right):
                guard NativeTypeDeclarations.supportsPublicValueType(member, authoredRecords: model.authoredStorageRecords),
                      (try? CompiledValueType.preservingUnion(left, right, namedDomains: program.enums.domains)) != nil else { return false }
                pending.append(left)
                pending.append(right)
            case .array(let element):
                pending.append(element)
            case .set(let element) where nativeSetIdentity(for: member) != nil:
                pending.append(element)
            case .dictionary(let key, let value) where nativeDictionaryIdentities(for: member) != nil:
                pending.append(key)
                pending.append(value)
            default: return false
            }
        }
        return true
    }

    func valueTypeDeclarations() throws -> [DeclSyntax] {
        var declarations: [DeclSyntax] = []
        var publicTypes: Set<CompiledValueType> = []
        var storedTypes: Set<CompiledValueType> = []
        var stored: [CompiledValueType] = []
        var pending: [CompiledValueType] = []
        let api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions)
        pending += api.variables.compactMap { program.variableTypes[$0.id] }
        pending += program.layout.parameters.compactMap { program.bindingTypes[$0.binder] }
        stored += program.variableTypes.values
        for action in api.actions {
            pending += action.bindings.compactMap { $0.isPublic ? program.bindingTypes[$0.binder] : nil }
        }
        while let type = pending.popLast() {
            guard publicTypes.insert(type).inserted else { continue }
            pending += type.components
        }
        while let type = stored.popLast() {
            guard storedTypes.insert(type).inserted else { continue }
            stored += type.components
        }
        func access(_ type: CompiledValueType) -> String {
            if publicTypes.contains(type) { return "public " }
            if storedTypes.contains(type) { return "" }
            return model.surface.isOwnPart ? "fileprivate " : "private "
        }
        for (index, element) in typeDeclarations.identityElements.enumerated() {
            var identityEmitter = self
            // The policy's Element alias must not capture a source enum named Element.
            identityEmitter.sourceNominalPrefix = model.typeName
            if identityIsSourceType(element) {
                declarations += try nativeDeclarations("\(access(element))typealias _SetIdentity\(index) = \(try identityEmitter.swiftType(element))")
                continue
            }
            let bodies = try identityEmitter.structuralIdentityBodies(fields: [], cases: [], includingPublicState: false, value: element)
            let exposed = publicTypes.contains(element)
            let typeAccess = access(element)
            let memberAccess = exposed ? "public " : ""
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            \(typeAccess)enum _SetIdentity\(index): SwiftTLA._NativeSetIdentity {
                \(memberAccess)typealias Element = \(try identityEmitter.swiftType(element))
                \(memberAccess)static func equal(_ lhs: Element, _ rhs: Element) -> \(nativeBoolType) {
                    \(bodies.equality)
                }
                \(memberAccess)static func hash(_ value: Element, into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
                    \(bodies.hashing)
                }
            }
            """)
        }
        let modelValues = typeDeclarations.modelValueCases.sorted { $0.key < $1.key }
        if !modelValues.isEmpty {
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            public enum _ModelValue: \(nativeStringType), Hashable, Sendable {
                \(modelValues.map { "case \($0.value) = \(String(reflecting: $0.key))" }.joined(separator: "\n"))
            }
            """)
        }
        for (index, type) in typeDeclarations.unions.enumerated() {
            guard let alternatives = type.unionAlternatives else { throw unsupported("native union alternatives") }
            let typeAccess = access(type)
            let cases = try alternatives.enumerated().map {
                "case \(unionCase(type, index: $0.offset))(\(try swiftType($0.element)))"
            }.joined(separator: "\n")
            var value = try nativeDeclarations("""
            \(typeAccess)enum NativeUnion\(index): Hashable, Sendable {
                \(cases)
            }
            """)
            try addStructuralIdentity(to: &value, cases: alternatives.enumerated().map {
                (name: unionCase(type, index: $0.offset), types: [$0.element])
            })
            declarations += value
        }
        for type in typeDeclarations.records {
            let elements: [CompiledValueType]
            switch type {
            case .tuple(let items): elements = items
            case .record(let fields), .nominalRecord(_, let fields): elements = fields.map(\.type)
            default: throw unsupported("record declaration")
            }
            let memberAccess = publicTypes.contains(type) ? "public " : ""
            let fields = try elements.enumerated().map { "\(memberAccess)let \(fieldName(type, index: $0.offset)): \(try swiftType($0.element))" }.joined(separator: "\n")
            let parameters = try elements.enumerated().map { "\(fieldName(type, index: $0.offset)) _field\($0.offset): \(try swiftType($0.element))" }.joined(separator: ", ")
            let assignments = elements.indices.map { "self.\(fieldName(type, index: $0)) = _field\($0)" }.joined(separator: "\n")
            let typeAccess = access(type)
            let formalFields: [String]
            switch type {
            case .record(let fields), .nominalRecord(_, let fields):
                formalFields = elements.allSatisfy { [.int, .bool, .string].contains($0) } ? fields.map(\.name) : []
            default:
                formalFields = []
            }
            let formalConformance = formalFields.isEmpty ? "" : ", SwiftTLA._GeneratedRecordValue"
            let formalMembers = formalFields.isEmpty ? "" : "\n" + nativeRecordValueMembers(fields: formalFields, access: memberAccess)
            var value = try nativeDeclarations("""
            \(typeAccess)struct \(typeDeclarations.names[type]!): Hashable, Sendable\(formalConformance) {
                \(fields)
                \(memberAccess)init(\(parameters)) { \(assignments) }\(formalMembers)
            }
            """)
            try addStructuralIdentity(to: &value, fields: elements.enumerated().map {
                (name: fieldName(type, index: $0.offset, escaped: false), type: $0.element)
            })
            declarations += value
        }
        for (index, members) in typeDeclarations.finiteValues.enumerated() {
            declarations += try nativeDeclarations("""
            public enum NativeValue\(index): Hashable, Sendable {
                \(members.indices.map { "case \(finiteCaseName(members, index: $0))" }.joined(separator: "\n"))
            }
            """)
        }
        return declarations
    }

    func actionDeclarations() throws -> [DeclSyntax] {
        var identityCases: [(name: String, types: [CompiledValueType])] = []
        let cases = try model.api.actions.map { api in
            let bindings = api.bindings.filter(\.isPublic)
            identityCases.append((name: api.swiftIdentifier,
                types: bindings.map { program.bindingTypes[$0.binder]! }))
            let parameters = try bindings.map { binding in
                "\(binding.declarationPrefix)\(try swiftType(program.bindingTypes[binding.binder]!))"
            }.joined(separator: ", ")
            return "case \(api.swiftIdentifier)" + (parameters.isEmpty ? "" : "(\(parameters))")
        }.joined(separator: "\n")
        if let action = model.authoredHeader?.actions {
            return action == "Action" ? [] : try nativeDeclarations("public typealias Action = \(action)")
        }
        var declarations = try nativeDeclarations("""
        public enum Action: Hashable, Sendable {
            \(cases)
        }
        """)
        try addStructuralIdentity(to: &declarations, cases: identityCases)
        return declarations
    }

    func executionPublicState(values: (VariableID) throws -> String) rethrows -> String {
        let fields = try model.api.variables.map {
            "\($0.argumentLabel): \(authoredStateValue($0.id, from: try values($0.id)))"
        }.joined(separator: ", ")
        return "State(\(fields))"
    }

    private func branchLocationDeclarations() throws -> [DeclSyntax] {
        guard !branchLocations.isEmpty else { return [] }
        let locations = branchLocations.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ",\n")
        return try nativeDeclarations(
            "public static var authoredBranchLocations: [\(nativeIntType): SwiftTLA.AuthoredBranchLocation] { [\(locations)] }")
    }

    private func initialFailureBindingsSource(
        _ prefix: ArraySlice<(variable: VariableID, initialization: CompiledVariableInitialization)>,
        fragments: NativeExpressionFragments
    ) throws -> String {
        let captures = prefix.map { variable($0.variable) }
        let entries = try prefix.map { entry in
            let value = program.layout.variables[entry.variable.ordinal].declaration.name == TransitionEffectCall.root
                ? "SwiftTLA.TLAValue.tuple(try \(variable(entry.variable)).map { try $0.formalValue })"
                : try formalValue(variable(entry.variable), type: program.variableTypes[entry.variable]!)
            let projected = fragments.insert(value)
            return "SwiftTLA._nativeFormalProjectionEntry(\(formalTokens), at: \(entry.variable.ordinal), value: \(projected))"
        }
        let capture = captures.isEmpty ? "" : "[" + captures.joined(separator: ", ") + "] in "
        return "{ \(capture)try SwiftTLA._nativeFormalProjection([\(entries.joined(separator: ", "))]) }"
    }

    private func selectedInitialRead(_ id: VariableID, field: String) throws -> String {
        if needsStateProjection(id) {
            let value = try nativeStateValue(id, from: "$0.\(field)")
            let effect = storesAuthoredString(id) ? "" : "try "
            return "\(effect)_selectedInitial.map { \(value) }"
        }
        return "_selectedInitial.map(\\.\(field))"
    }

    /// Swift executes stored defaults before the written init body. The IR also contains
    /// compiler-owned control cells, which are initialized only after projecting the authored state.
    private mutating func initialStateSource(fragments: NativeExpressionFragments, roles: String? = nil) throws -> String {
        let facts = model.surface.authoredStruct
        let names = model.api.variables
        let starts = program.behavior.initializations
        let ordered = try (facts?.startChoices ?? []).map { name in
            guard let field = names.first(where: { $0.argumentLabel == name }) else {
                throw unsupported("the checked start has no stored field for \(name)")
            }
            return field.id
        }
        let visible = Set(names.map(\.id))
        let hidden = starts.filter { !visible.contains($0.variable) }
        var needed: Set<VariableID> = []
        func reads(_ expression: IRExpr) {
            var pending = [expression]
            var functions: Set<ResolvedFunctionID> = []
            while let next = pending.popLast() {
                switch next.operation {
                case .stateVariable(let id): needed.insert(id)
                case .call(let id):
                    if functions.insert(id).inserted { pending.append(program[id].body) }
                default: break
                }
                pending.append(contentsOf: next.children)
            }
        }
        for entry in hidden {
            switch entry.initialization {
            case .value(let value), .memberOf(let value): reads(value)
            }
        }
        let controlReads = needed
        needed.removeAll(keepingCapacity: true)
        for item in starts.reversed() where visible.contains(item.variable) {
            switch item.initialization {
            case .value(let value):
                if needed.contains(item.variable) { reads(value) }
            case .memberOf(let domain): reads(domain)
            }
        }

        // Bind only checked offers and the fields their domains actually need. Swift evaluates
        // all other user expressions, including those whose faults have no throwing override.
        var code = ""
        let holding = roles != nil
        let bindingOwner = holding ? "Self" : "State"
        var prefix = Array(starts.prefix(0))
        func binding(_ id: VariableID) -> String { "_choice\(id.ordinal)" }
        var pending = starts.filter { entry in
            guard visible.contains(entry.variable) else { return false }
            if case .memberOf = entry.initialization { return true }
            return needed.contains(entry.variable)
        }
        var domainReads: [VariableID: Set<VariableID>] = [:]
        for item in pending {
            let expression: IRExpr
            switch item.initialization {
            case .value(let value), .memberOf(let value): expression = value
            }
            needed.removeAll(keepingCapacity: true)
            reads(expression)
            domainReads[item.variable] = needed
        }
        var bound: Set<VariableID> = []
        var request = ordered[...]
        while !pending.isEmpty {
            guard let index = pending.firstIndex(where: { entry in
                guard domainReads[entry.variable]!.isSubset(of: bound) else { return false }
                if case .memberOf = entry.initialization { return entry.variable == request.first }
                return true
            }) else { throw unsupported("initial choice has no earlier Swift binding") }
            let entry = pending.remove(at: index)
            let id = entry.variable
            let type = program.variableTypes[id]!
            let name = variable(id)
            let before = try initialFailureBindingsSource(prefix[...], fragments: fragments)
            let read = "try SwiftTLA._checkedInitialValue(at: \(id.ordinal), projectingBefore: \(before)"
            switch entry.initialization {
            case .value(let expression):
                code += "let \(name): \(try swiftType(type)) = \(read)) { \(try self.expression(expression, state: "")) }\n"
            case .memberOf(let expression):
                request = request.dropFirst()
                code += try initialChoice(id, expression: expression, read: read, holding: holding)
                code += """
                let \(binding(id)) = _choices.binding(\(authoredStateValue(id, from: name)), for: \\\(bindingOwner).\(stateMemberNames[id]!))

                """
            }
            bound.insert(id)
            prefix.append(entry)
        }

        guard request.isEmpty else { throw unsupported("a Swift choice has no checked offer") }
        let settings = (facts?.startParameters ?? []).map { "\($0): configuration.`\($0)`" }
        let arguments = settings.joined(separator: ", ")
        let make = "\(model.surface.typeName)(\(arguments))"
        let supply = ordered.map(binding).joined(separator: ", ")
        if let roles {
            code += """
            \(roles)
            let _model = SwiftTLA._withInitialBindings([\(supply)], members: _members) { \(make) }

            """
        } else {
            if !names.isEmpty {
                let build = supply.isEmpty && !model.surface.isOwnPart
                    ? make : "SwiftTLA._withInitialBindings([\(supply)]) { \(make) }"
                code += "let _model = \(build)\n"
            }
            // A stored default retains its authored spelling. Normalize the resulting string
            // while copying it into the initial state, before selection and control reads.
            let fields = names.map { field in
                let value = "_model.\(field.swiftIdentifier)"
                let string = program.variableTypes[field.id] == .string
                    && program.layout.variables[field.id.ordinal].authoredSwiftType == .swiftString
                let stored = string ? "SwiftTLA._nativeSwiftString(\(value))" : value
                return "\(field.argumentLabel): \(stored)"
            }.joined(separator: ", ")
            code += "let _start = State(\(fields))\n"
            code += "guard SwiftTLA._nativeInitialMatches(_selectedInitial, _start) else { continue }\n"
        }
        let stored = holding ? "_model" : "_start"
        for field in names where controlReads.contains(field.id) && !bound.contains(field.id) {
            code += "let \(variable(field.id)) = \(try nativeStateValue(field.id, from: "\(stored).\(field.swiftIdentifier)"))\n"
        }
        for entry in hidden {
            let id = entry.variable
            if program.layout.variables[id.ordinal].declaration.name == TransitionEffectCall.root {
                code += "let \(variable(id)): [SwiftTLA.TransitionEffectObservation] = []\n"
            } else {
                let type = try swiftType(program.variableTypes[id]!)
                let before = try initialFailureBindingsSource(prefix[...], fragments: fragments)
                let read = "try SwiftTLA._checkedInitialValue(at: \(id.ordinal), projectingBefore: \(before)"
                switch entry.initialization {
                case .value(let expression):
                    code += "let \(variable(id)): \(type) = \(read)) { \(try self.expression(expression, state: "")) }\n"
                case .memberOf(let expression):
                    code += try initialChoice(id, expression: expression, read: read, holding: holding)
                }
            }
            prefix.append(entry)
        }
        if holding {
            let controls = try initialControl(receiver: "_root", source: "")
            if controls.positions.isEmpty && controls.setting.isEmpty {
                code += "result.append(_model)\n"
            } else {
                code += "var _root = _model\n"
                code += (controls.positions + controls.setting).joined(separator: "\n")
                code += "\nresult.append(_root)\n"
            }
        } else {
            let controls = hidden.map { ", \(variable($0.variable)): \(variable($0.variable))" }.joined()
            code += "SwiftTLA._appendNativeOutcome(&result, Snapshot(state: _start\(controls)))\n"
        }
        return code
    }

    /// Keep the domain lazy and out of the nested fault and choice closures.
    private mutating func initialChoice(_ id: VariableID, expression: IRExpr, read: String, holding: Bool) throws -> String {
        let name = variable(id)
        let type = try swiftType(program.variableTypes[id]!)
        return """
        func \(name)_offer() throws -> [\(type)] {
            \(try initialOffer(id, expression: expression, holding: holding))
        }
        guard let \(name): \(type) = \(read), {
            try _choices.next(\(name)_offer)
        }) else { continue }

        """
    }

    private mutating func initialOffer(_ id: VariableID, expression: IRExpr, holding: Bool) throws -> String {
        let name = variable(id)
        let type = program.variableTypes[id]!
        var code = ""
        let randomSubsetOperands: (count: IRExpr, domain: IRExpr)?
        if case .randomSubset = expression.computation.operation {
            randomSubsetOperands = (expression.computation.children[0], expression.computation.children[1])
        } else {
            randomSubsetOperands = nil
        }
        if let operands = randomSubsetOperands {
            code += "let \(name)_sampleLimit = \(try self.expression(operands.count, state: ""))\n"
            code += "try SwiftTLA._nativeValidateRandomSubsetCount(\(name)_sampleLimit)\n"
        }
        let candidateSource: String
        if let operands = randomSubsetOperands {
            let domain = try self.expression(operands.domain, state: "")
            let sample: String
            let exhaustive: String
            if case .functionSet = operands.domain.operation,
               case .set(.dictionary) = expression.computation.resultType {
                let from = try self.expression(operands.domain.children[0], state: "")
                let to = try self.expression(operands.domain.children[1], state: "")
                let forming = ", forming: \(try swiftType(expression.computation.resultType)).self"
                sample = "try SwiftTLA._nativeRandomFunctionSubset(upTo: \(name)_sampleLimit, from: \(from), to: \(to)\(forming))"
                exhaustive = "try SwiftTLA._nativeRandomFunctionInitialSupport(upTo: \(name)_sampleLimit, from: \(from), to: \(to)\(forming))"
            } else {
                sample = "try SwiftTLA._nativeRandomSubset(\(name)_sampleLimit, from: \(domain))"
                exhaustive = "try SwiftTLA._nativeRandomSubsetInitialSupport(upTo: \(name)_sampleLimit, from: \(domain))"
            }
            candidateSource = "SwiftTLA._nativeSorted(_sampleRandomSubset ? (\(sample)) : (\(exhaustive)), by: \(try ordering(type)))"
        } else if case .setMap(let index) = expression.operation,
                  case .tupleDynamicAccess = expression.children[0].operation,
                  case .boundValue(let binding) = expression.children[0].children[1].operation, binding == index,
                  case .domain = expression.children[1].operation,
                  expression.children[1].children[0].repeats(expression.children[0].children[0]),
                  case .array = expression.children[0].children[0].resultType {
            // A collection converted to a membership set retains its written order for first-fault
            // enumeration. A repeated member still describes only one initial alternative.
            candidateSource = "SwiftTLA._initialMembers(\(try self.expression(expression.children[0].children[0], state: "")))"
        } else if let members = try nominalSetElements(expression, state: "") {
            candidateSource = "\(members).sorted(by: \(try crossOrdering(type, type)))"
        } else {
            candidateSource = "\(try self.expression(expression, state: "")).sorted(by: \(try ordering(type)))"
        }
        if !holding, let field = stateMemberNames[id] {
            let selecting = try selectedInitialRead(id, field: field)
            let membershipDomain = randomSubsetOperands?.domain ?? expression
            let membership = IRExpr(operation: .in, resultType: .bool, children: [
                IRExpr(operation: .stateVariable(id), resultType: type, children: []),
                membershipDomain
            ])
            let eligible = randomSubsetOperands == nil
                ? "\(name)_isMember"
                : "\(name)_sampleLimit > 0 && \(name)_isMember"
            let membershipSource = try self.expression(membership, state: "")
            code += """
            return try SwiftTLA._nativeInitialCandidates(
                selecting: \(selecting),
                enumerate: { \(candidateSource) },
                contains: { \(name) in
                let \(name)_isMember = \(membershipSource)
                return \(eligible)
                }
            )
            """
        } else {
            code += "return " + candidateSource
        }
        return code
    }

    /// Supply the selected roles and the owner's own checked offers to one
    /// construction of the complete value. Child choices follow their owner.
    mutating func ownedInitialDeclarations(for system: WiredSystemSyntax.System, memberSettings: [String: String]) throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let configuration = system.configuration.isEmpty ? "" : "let configuration = _configuration"
        let sampling = hasRandomSubsetInitializer ? "let _sampleRandomSubset = false" : ""
        let source = try SwiftBackend.initialValuesSource(system, memberSettings: memberSettings) { roles in
            let initial = try initialStateSource(fragments: fragments, roles: roles)
            return configuration + "\n" + sampling + "\n" + initial
        }
        return try fragments.declarations(source)
    }

    mutating func initialDeclarations(parameters: String, arguments: String) throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let source = try initialStateSource(fragments: fragments)
        let hasRandomSubset = hasRandomSubsetInitializer
        let appendedParameters = parameters.isEmpty ? "" : ", " + parameters
        let appendedArguments = arguments.isEmpty ? "" : ", " + arguments
        let samplingParameter = hasRandomSubset ? ", _sampleRandomSubset: \(nativeBoolType)" : ""
        let selection = hasRandomSubset ? ", _sampleRandomSubset: false" : ""
        let unselectedArguments = "_selectedInitial: nil as State?, _checking: true\(selection)\(appendedArguments)"
        // Require an explicit selection and mode. With defaults, an exact caller overload
        // of _initialStates(_selectedInitial:) can intercept startup and selected replay.
        let checking = "_checking: \(nativeBoolType)\(samplingParameter)\(appendedParameters)"
        let initial = try FunctionDeclSyntax(
            "private static func _initialStates(_selectedInitial: State?, \(raw: checking)) throws -> [Snapshot]"
        ) {
            fragments.statements("""
            var result: [Snapshot] = []
            let _choices = SwiftTLA._InitialChoices(checking: _checking)
            repeat {
                _choices.begin()
                \(source)
            } while _choices.advance()
            return result
            """)
        }
        let makeDefault: String
        var randomStart = ""
        if model.surface.authoredStruct?.hasPreferredStart == true {
            makeDefault = "return try Self.makeMachine(\(model.surface.typeName).initial\(appendedArguments))"
        } else {
            // A model with several starts (`#anyOf`) starts from one at random, as a step takes a `#oneOf`.
            let labelled = arguments.isEmpty ? "" : arguments + ", "
            makeDefault = """
            var generator = SwiftTLA._NativeSystemGenerator()
            return try Self.makeMachine(\(labelled)using: &generator)
            """
            randomStart = """
            /// Starts the model from one of its initial states, each equally likely, drawn from `generator`.
            public static func makeMachine(\(parameters.isEmpty ? "" : parameters + ", ")using generator:
                inout some SwiftTLA._NativeRandomNumberGenerator) throws -> Self {
                let execution = try SwiftTLA._randomNativeOutcome(
                    Self._initialStates(_selectedInitial: nil as State?, _checking: false\(selection)\(appendedArguments)) as [Snapshot],
                missing: .noInitialState, using: &generator)
                return Self(execution: execution\(appendedArguments))
            }
            """
        }
        var declarations = [DeclSyntax(initial)]
        declarations += try nativeDeclarations("""
        public static func initialMachines(\(parameters)) throws -> [Self] {
            SwiftTLA._mapNativeOutcomes(try Self._initialStates(\(unselectedArguments)) as [Snapshot]) { Self(execution: $0\(appendedArguments)) }
        }
        public static func makeMachine(\(parameters)) throws -> Self {
            \(makeDefault)
        }
        \(randomStart)
        public static func makeMachine(_ initial: State\(appendedParameters)) throws -> Self {
            let execution = try SwiftTLA._singleNativeOutcome(
                Self._initialStates(_selectedInitial: initial as State?, _checking: false\(selection)\(appendedArguments)) as [Snapshot],
                missing: .invalidInitialState, ambiguous: .ambiguousInitialState)
            return Self(execution: execution\(appendedArguments))
        }
        """)
        if hasRandomSubset {
            declarations += try nativeDeclarations("""
            public static func sampledInitialMachines(\(parameters)) throws -> [Self] {
                SwiftTLA._mapNativeOutcomes(try Self._initialStates(
                    _selectedInitial: nil as State?, _checking: true, _sampleRandomSubset: true\(appendedArguments)) as [Snapshot]) {
                    Self(execution: $0\(appendedArguments))
                }
            }
            """)
        }
        if program.layout.variables.allSatisfy({ stateMemberNames[$0.id] != nil }) {
            let bindings = try program.layout.variables.enumerated().map { index, variable in
                let token = "SwiftTLA._nativeFormalProjectionToken(\(formalTokens), at: \(index))"
                let type = try swiftType(program.variableTypes[variable.id]!)
                return "guard let _decoded\(variable.id.ordinal) = _saved._restoringField(\(token), as: \(type).self) else { return nil }"
            }.joined(separator: "\n")
            let state = executionPublicState { "_decoded\($0.ordinal)" }
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            public static func _recordedInitial(_ _saved: SwiftTLA.TLAStateProjection\(appendedParameters)) throws -> Self? {
                guard _saved.entries.count == \(program.layout.variables.count) else { return nil }
                \(bindings)
                return try Self.makeMachine(\(state)\(appendedArguments))
            }
            """)
        }
        if hasRandomSubset {
            declarations += try selectedInitialDeclarations(arguments: arguments)
        }
        return declarations
    }

    private func selectedInitialDeclarations(arguments: String) throws -> [DeclSyntax] {
        let decoded = try program.layout.variables.enumerated().compactMap { index, variable -> String? in
            guard stateMemberNames[variable.id] != nil else { return nil }
            let type = program.variableTypes[variable.id]!
            return """
            guard let _json\(index) = formalJSON.value(for: SwiftTLA._nativeFormalProjectionToken(\(formalTokens), at: \(index))) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: \(String(reflecting: variable.formalName)))
            }
            let _decoded\(variable.id.ordinal): \(try swiftType(type)) = \(try formalJSONValue("_json\(index)", type: type))
            """
        }.joined(separator: "\n")
        let state = executionPublicState { "_decoded\($0.ordinal)" }
        let appendedArguments = arguments.isEmpty ? "" : ", \(arguments)"
        return try nativeDeclarations("""
        @_documentation(visibility: internal)
        public func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self? {
            guard formalJSON.count == \(program.layout.variables.count) else { return nil }
            do {
                \(decoded)
                return try Self.makeMachine(\(state)\(appendedArguments))
            } catch is TLAStateProjectionDiagnostic {
                return nil
            } catch GeneratedMachineError.invalidInitialState {
                return nil
            }
        }
        """)
    }

    mutating func actionDomain(_ binding: CompiledActionBinding, state: String) throws -> String {
        if let members = try nominalSetElements(binding.domain, state: state) { return members }
        if let members = binding.literalMembers {
            let element = program.bindingTypes[binding.binder]!
            if members.isEmpty { return "[\(try swiftType(element))]()" }
            return "[\(try members.map { try literal($0, as: element) }.joined(separator: ", "))]"
        }
        return try expression(binding.domain, state: state)
    }

    /// The values of one action parameter on the author's struct, and whether a value is one of them.
    struct AuthoredDomain {
        /// The values the checker walks, in the order of `SwiftTLA._authoredDomain`.
        let values: String
        /// Whether `value` is a member, by the collection's own `contains`; `nil` when every value is, as for a value only
        /// the holder sends.
        let membership: ((_ value: String) -> String)?
        /// Whether either expression reads the author's struct.
        let readsModel: Bool
    }

    /// The values of `binding` of `action`, read from the author's struct `loaded`: the methods the macro declares for
    /// the parameter's `@In(values)` (`StructModelSyntax.domainFunctions`), which evaluate the author's own expression, or
    /// the values of the parameter's type for a Bool or finite enum parameter written without one.
    func authoredDomain(_ binding: CompiledActionBinding, of action: CompiledAction, loaded: String) throws -> AuthoredDomain {
        guard let authored = model.surface.authoredStruct, let method = authoredMethod(of: action.id),
              let index = action.bindings.firstIndex(where: { $0.binder == binding.binder }) else {
            throw unsupported("a parameter of '\(action.renderedName)' whose values the machine cannot read from the author's struct")
        }
        let name = method.name
        let function: String?
        if let turn = method.turn {
            // The family ID has the same finite domains as an action parameter.
            let process = authored.processes[turn.process]
            guard let family = process.family, index == 0 else {
                throw unsupported("a parameter of turn '\(name)' that is not the process identifier")
            }
            function = family.domain == .wholeType ? nil
                : GeneratedSurface.AuthoredStruct.processDomainFunctionName + positionSuffix(of: turn.process)
        } else {
            guard let method = authored.actions[name], method.domains.count == action.bindings.count else {
                throw unsupported("a parameter of '\(name)' without its domain")
            }
            if method.sentByHolder.contains(index) {
                // Only the holder calls the action, with a value it computed: the model alone tries none, and the
                // holder's value is the author's argument, never refused for not being one of some values.
                let element = program.bindingTypes[binding.binder]!
                return AuthoredDomain(values: "([] as [\(try swiftType(element))])", membership: nil, readsModel: false)
            }
            function = method.domains[index]
        }
        if let function {
            return AuthoredDomain(values: "\(loaded).\(function)()",
                membership: { "\(loaded).\(function)(contains: \($0))" }, readsModel: true)
        }
        // A Bool or a finite enum ranges over every value of its type, which the compiler knows: one generated domain
        // (`finiteDomainDeclarations`) that every use reads.
        guard try finiteDomain(binding) != nil else {
            throw unsupported("a parameter of '\(name)' with neither `@In` nor a finite type")
        }
        let values = "\(admissionOwner).\(finiteDomainName(name, index: index))"
        return AuthoredDomain(values: values, membership: { "\(values).contains(\($0))" }, readsModel: false)
    }

    /// A holder enumerates and checks its own arguments on the authored value.
    var admissionOwner: String { model.surface.isOwnPart ? model.typeName : "Self" }

    /// The name of the one generated domain of parameter `index` of the author's method `method`.
    private func finiteDomainName(_ method: String, index: Int) -> String {
        "_domain_\(method.filter { $0 != "`" })_\(index)"
    }

    /// Every value of a Bool or finite enum parameter written without `@In`, in the canonical order of
    /// `SwiftTLA._authoredDomain`, or nil for a parameter with an `@In` domain or of another type.
    private func finiteDomain(_ binding: CompiledActionBinding) throws -> String? {
        let members: [CompiledValue]
        if let literal = binding.literalMembers {
            members = literal
        } else if case .value(.set(let values)) = binding.domain.operation {
            // An inferred finite enum domain is a formal set. Render its members in the same canonical
            // order _authoredDomain uses at runtime, independently of Swift's randomized Set iteration.
            members = values.sorted()
        } else {
            return nil
        }
        let element = program.bindingTypes[binding.binder]!
        return "SwiftTLA._authoredDomain([\(try members.map { try literal($0, as: element) }.joined(separator: ", "))]"
            + " as [\(try swiftType(element))])"
    }

    /// The one domain of each finite parameter written without `@In`, which guarding a sent action, guarding it in
    /// place (`_admits`) and enumerating candidates all read. A generic machine has no static stored properties, so it
    /// computes its domain.
    func finiteDomainDeclarations() throws -> [DeclSyntax] {
        guard let authored = model.surface.authoredStruct else { return [] }
        var declarations: [String] = []
        for action in program.behavior.actions {
            guard let method = authoredMethod(of: action.id) else { continue }
            if method.turn == nil {
                guard let domains = authored.actions[method.name]?.domains, domains.count == action.bindings.count else { continue }
                for (index, binding) in action.bindings.enumerated() where domains[index] == nil {
                    guard let values = try finiteDomain(binding) else { continue }
                    let type = try swiftType(program.bindingTypes[binding.binder]!)
                    let name = finiteDomainName(method.name, index: index)
                    declarations.append(program.typeParameters.isEmpty
                        ? "static let \(name): [\(type)] = \(values)"
                        : "static var \(name): [\(type)] { \(values) }")
                }
            } else if let turn = method.turn, let family = authored.processes[turn.process].family, family.domain == .wholeType,
                      let binding = action.bindings.first, let values = try finiteDomain(binding) {
                let type = try swiftType(program.bindingTypes[binding.binder]!)
                let name = finiteDomainName(method.name, index: 0)
                declarations.append(program.typeParameters.isEmpty
                    ? "static let \(name): [\(type)] = \(values)"
                    : "static var \(name): [\(type)] { \(values) }")
            }
        }
        return try nativeDeclarations(Array(Set(declarations)).sorted().joined(separator: "\n"))
    }

    mutating func enabledDeclarations(configurationParameters: String, configurationArguments: String) throws -> [DeclSyntax] {
        guard !enabledActionIDs.isEmpty else { return [] }
        var declarations: [DeclSyntax] = []
        for index in program.behavior.enabledActionIndices {
            let action = program.behavior.actions[index]
            guard enabledActionIDs.contains(action.id) else { continue }
            let unary = action.bindings.count == 1
            let selectionParameter = try unary ? ", for selected: \(swiftType(program.bindingTypes[action.bindings[0].binder]!))? = nil" : ""
            var loops = ""
            var closing = ""
            var arguments: [String] = []
            var selectedMembership: (name: String, source: String?)?
            // The author's struct holds the state; each `@In` domain is the author's expression evaluated on it.
            let authored = try action.bindings.map { try authoredDomain($0, of: action, loaded: "_model") }
            let projectsModel = authored.contains(where: \.readsModel)
            let projections = projectsModel
                ? ["let _model = try Self._authoredModel(state\(configurationArguments))"] : []
            if unary {
                let name = binder(action.bindings[0].binder)
                selectedMembership = (name, authored[0].membership.map { $0(name) })
            }
            for (binding, domain) in zip(action.bindings, authored.map(\.values)) {
                let name = binder(binding.binder)
                loops += "for \(name) in \(domain) {\n"
                closing += "}\n"
                arguments.append("\(name): \(name)")
            }
            let extra = arguments.isEmpty ? "" : ", " + arguments.joined(separator: ", ")
            // The author's step takes the struct loaded once for the state, here the one the domains read when they read it.
            let load = [projectsModel ? "let _loaded: \(loadedModelType) = .success(_model)" : loadedModel(of: "state", configurationArguments)]
            let visit = "_visitSuccessors\(action.id.ordinal)(from: state\(extra)\(configurationArguments), model: _loaded)"
            let step = """
                var enabled = false
                try \(visit) { _, _ in enabled = true }
                if enabled { return true }
                """
            // One selected argument is tested against the domain; only a search for any argument walks it.
            var selectedStep = ""
            if let selectedMembership {
                selectedStep = """
                if let \(selectedMembership.name) = selected {
                    \(selectedMembership.source.map { "guard \($0) else { return false }" } ?? "")
                    \(step)
                    return false
                }
                """
            }
            let evaluation = """
                \((projections + load).joined(separator: "\n"))
                \(selectedStep)
                \(loops)
                \(step)
                \(closing)
                return false
                """
            declarations += try nativeDeclarations("""
            private static func _isEnabled\(action.id.ordinal)(in state: Snapshot\(selectionParameter)\(configurationParameters)) throws -> \(nativeBoolType) {
                \(evaluation)
            }
            """)
        }
        return declarations
    }

    /// Control belongs to the same struct whether its values are the checked
    /// start bindings or cells being restored from a leaf's saved state.
    private mutating func initialControl(
        receiver: String, source: String
    ) throws -> (arguments: [String], positions: [String], setting: [String]) {
        guard let authored = model.surface.authoredStruct else { return ([], [], []) }
        var positions: [String] = [], arguments: [String] = []
        // `position` in the author's struct reads where each process stands in this state.
        for (ordinal, process) in authored.processes.enumerated() {
            guard let counter = counter(of: ordinal) else { continue }
            let slot = source + variable(counter.id)
            // The loader and the turn use the same conversion from a member to the stored position key.
            var key = ""
            if process.family != nil, let turn = process.turns.first,
               let action = emittedActions.first(where: { $0.declaration.name == turn.action }),
               let binding = action.bindings.first?.binder,
               let read = try processKey(binding, for: counter.id), read != binder(binding) {
                key = ", key: { \(binder(binding)) in \(read) }"
            }
            let suffix = positionSuffix(of: ordinal)
            let value = process.family != nil
                ? "SwiftTLA._authoredPositions(\(slot), \(positionOwner)._authoredPosition\(suffix)\(key))"
                : "\(positionOwner)._authoredPosition\(suffix)(\(slot))"
            if model.surface.isOwnPart {
                positions.append("\(receiver)._swiftTLAPosition\(suffix) = \(value)")
            } else {
                arguments.append("position\(suffix): " + value)
            }
        }
        // The struct keeps the process's kept values beside its position (`keptFields`).
        var setting = (keptFields() ?? []).map { "\(receiver).\($0.property) = \(source)\(variable($0.variable))" }
        if startsOwnedFamilies { setting.append("\(receiver)._swiftTLAFamiliesStarted = true") }
        if model.effectsType != nil, let slot = program.layout.variables.first(where: { $0.declaration.name == TransitionEffectCall.root }) {
            setting.append("\(receiver)._swiftTLAArriving = \(source)\(variable(slot.id))")
        }
        return (arguments, positions, setting)
    }

    /// The author's struct holding one state of one configuration: its stored properties and, in a process model, where
    /// the process stands. A step and a claim both start from it, so `position` reads the same in both. It is built with
    /// the loading initializer the model's extension declares, which runs nothing of the author's `init`.
    mutating func authoredModelFunction(configurationParameters: String) throws -> String? {
        guard let authored = model.surface.authoredStruct else { return nil }
        // State and Configuration hold the author's own types, so each moves as it is.
        var arguments = ["_swiftTLALoading: state.state"]
        if !machineArguments.isEmpty { arguments.append(machineArguments) }
        guard program.layout.variables.allSatisfy({ stateMemberNames[$0.id] != nil || $0.declaration.origin != .source }) else {
            throw unsupported("a stored field outside State")
        }
        let (argumentsForPosition, positions, setting) = try initialControl(receiver: "model", source: "state.")
        arguments += argumentsForPosition
        let load = authoredLoad(model.surface.typeName, arguments: arguments)
        if model.surface.isOwnPart, !authored.processes.isEmpty || model.effectsType != nil {
            let updates = positions + setting
            let save = updates.joined(separator: "\n")
            return """
            fileprivate static func _restoreControl(_ state: Snapshot, into model: inout \(model.surface.typeName)) {
                \(save)
            }
            private static func _authoredModel(_ state: Snapshot\(configurationParameters)) throws -> \(model.surface.typeName) {
                var model = \(load)
                Self._restoreControl(state, into: &model)
                return model
            }
            """
        }
        let body = setting.isEmpty ? "return \(load)" : "var model = \(load)\n\(setting.joined(separator: "\n"))\nreturn model"
        return """
        private static func _authoredModel(_ state: Snapshot\(configurationParameters)) throws -> \(model.surface.typeName) {
            \(body)
        }
        """
    }

    /// The author's struct loaded once for a state, or the error loading it threw. A step or claim that reads the struct
    /// takes it from here, and throws the error where it would have loaded the struct itself.
    var loadedModelType: String { "SwiftTLA._AuthoredLoad<\(model.surface.typeName)>" }

    /// Declares `_loaded`: `state` loaded once into the author's struct, or the error loading it threw.
    func loadedModel(of state: String, _ configurationArguments: String) -> String {
        "let _loaded: \(loadedModelType) = SwiftTLA._authoredLoad { try Self._authoredModel(\(state)\(configurationArguments)) }"
    }

    func authoredLoad(_ type: String, arguments: [String]) -> String {
        // A label in an argument list is never escaped, whatever word it is.
        let plain = arguments.map { argument -> String in
            guard argument.hasPrefix("`"), let end = argument.dropFirst().firstIndex(of: "`"),
                  argument[argument.index(after: end)...].hasPrefix(":") else { return argument }
            return String(argument[argument.index(after: argument.startIndex)..<end]) + argument[argument.index(after: end)...]
        }
        return "\(type)(\(plain.joined(separator: ", ")))"
    }

    /// Loads `state` into the author's struct as `_model` and returns `read`.
    func authoredModelRead(_ read: String, needsEnabledness: Bool, configurationArguments: String) -> String {
        """
        let _model = try Self._authoredModel(state\(configurationArguments))
        return \(authoredModelValue(read, needsEnabledness: needsEnabledness, machine: "Self(execution: state\(configurationArguments))"))
        """
    }

    /// `read` on `_model`. A claim that asks `isEnabled(.action(...))` gets the machine's answer for the same state.
    private func authoredModelValue(_ read: String, needsEnabledness: Bool, machine: String) -> String {
        !needsEnabledness ? read : "try SwiftTLA._withAuthoredEnabledness({ (_action: Action) in "
            + "try \(machine).isEnabled(_action) }) { \(read) }"
    }

    /// The author's `Position` for each location each process can stand at: a step or `.finished`.
    func authoredProcessDeclarations() throws -> String? {
        let processes = authoredProcesses
        guard !processes.isEmpty else { return nil }
        return try processes.indices.map { ordinal in
            let process = processes[ordinal]
            var positions = try process.turns.indices.map { index in
                (try location(ofTurn: .init(process: ordinal, index: index)), ".`\(process.turns[index].name)`")
            }
            if let done = model.finishedLocations[ordinal] { positions.append((done.id, ".finished")) }
            var arms = positions.map { "case .location\($0.0.ordinal): return \($0.1)" }
            if Set(positions.map(\.0)).count < program.layout.controlLocations.count {
                arms.append(#"default: Swift.preconditionFailure("The process stands at a location that is no step of its function.")"#)
            }
            // A member whose turns run on its struct (`_authoredTurn`), and the one runtime (`_heldMachine`), store where
            // the process stands from the struct.
            // A member stored from its struct reads it too (`_systemStored`).
            let onStruct = locatesPosition || heldStored() != nil
            let suffix = positionSuffix(of: ordinal)
            let back = Set(positions.map(\.1)).count == positions.count
                && onStruct ? """

                    private static func _authoredLocation\(suffix)(_ position: \(model.surface.typeName).\(process.positions.name))
                        -> \(try swiftType(.controlLocation)) {
                        switch position {
                        \(positions.map { "case \($0.1): return .location\($0.0.ordinal)" }.joined(separator: "\n"))
                        \(positions.count < process.positions.cases.count
                            ? #"default: Swift.preconditionFailure("The process stands at a step it never reaches.")"# : "")
                        }
                    }
                    """ : ""
            var family = ""
            if !back.isEmpty, process.family != nil, let pc = counter(of: ordinal),
               let map = program.variableTypes[pc.id], let action = model.processTurnActions[ordinal].first,
               let binding = action.bindings.first?.binder, let type = nativeBinderTypes[binding] ?? program.bindingTypes[binding],
               let key = try processKey(binding, for: pc.id) {
                let storage = try swiftType(map)
                family = """
                    private static func _storedPositions\(suffix)(
                        _ places: [\(try swiftType(type)): \(model.surface.typeName).\(process.positions.name)]
                    ) -> \(storage) {
                        SwiftTLA._nativeDictionary(places.map { \(binder(binding)), position in
                            (\(key), Self._authoredLocation\(suffix)(position))
                        }, as: \(storage).self)
                    }
                    """
            }
            let stored = back + (family.isEmpty ? "" : "\n" + family)
            return """
            private static func _authoredPosition\(suffix)(_ location: \(try swiftType(.controlLocation))) -> \
            \(model.surface.typeName).\(process.positions.name) {
                switch location {
                \(arms.joined(separator: "\n"))
                }
            }\(stored)
            """
        }.joined(separator: "\n")
    }

    func location(ofTurn turn: MacroCompilation.ProcessTurn) throws -> ControlLocationID {
        guard model.turnLocations.indices.contains(turn.process), model.turnLocations[turn.process].indices.contains(turn.index),
              let location = model.turnLocations[turn.process][turn.index] else {
            throw unsupported("process turn \(turn.index) has no single control location")
        }
        return location
    }

    /// The author's method that `action` runs, when the machine steps through it.
    func authoredMethod(of action: ActionID) -> MacroCompilation.Method? {
        model.methods[action]
    }

    typealias ProcedureFrame = SwiftTLACheckedModel.Model.Process.Plan.Frame

    /// A frame saves its caller's arguments. The newest enclosing call with
    /// that parameter owns its value, or the slot still has its initial value.
    func procedureSlot(
        _ index: Int, in frames: ArraySlice<ProcedureFrame>, type: CompiledValueType, member: String?
    ) throws -> String {
        guard let caller = frames.first(where: { $0.arguments.indices.contains(index) }) else {
            guard let initial = AlgorithmProcedureParameterModel.initialValue(for: type) else {
                throw unsupported("a procedure slot without a default value")
            }
            return try literal(.init(formal: initial), as: type)
        }
        switch caller.arguments[index].kind {
        case .parameter:
            guard let member else { throw unsupported("a procedure argument that names a process outside a process family") }
            return member
        case .int(let number): return try literal(.integer(number), as: type)
        case .bool(let flag): return try literal(.boolean(flag), as: type)
        case .string(let text): return try literal(.string(text), as: type)
        default: throw unsupported("a procedure parameter that varies between calls")
        }
    }

    /// The gate has already followed each call and its return. Materialize
    /// the checked frames at the destination of the author's turn.
    func procedureVariables(
        _ slots: [String: Int], process ordinal: Int,
        destination: String, binding: BinderID?, storage: [VariableID: String]? = nil
    ) throws -> [VariableID: String] {
        let member = binding.map(binder)
        guard let plan = authoredProcesses[ordinal].plan else { throw unsupported("a procedure without a checked plan") }
        let done = model.finishedLocations[ordinal]
        let reached = try plan.turns.indices.compactMap { index -> (location: ControlLocationID, frames: [ProcedureFrame])? in
            guard plan.turns[index].frame != nil else { return nil }
            guard let frames = plan.frames(at: index) else { throw unsupported("cyclic return sites") }
            return (try location(ofTurn: .init(process: ordinal, index: index)), frames)
        }
        var values: [VariableID: String] = [:]
        for variable in program.layout.variables {
            let isStack = variable.declaration.origin == .procedureStack
            let slot = variable.declaration.origin == .compiler ? slots[variable.declaration.name] : nil
            guard isStack || slot != nil, let stored = program.variableTypes[variable.id] else { continue }
            var type = stored
            let entry = try processKey(binding, for: variable.id)
            if entry != nil, case .dictionary(_, let element) = stored { type = element }
            func value(_ frames: [ProcedureFrame]) throws -> String {
                if isStack {
                    return try procedureStack(frames, slots: slots, type: type, done: done?.id, member: member, process: ordinal)
                }
                guard let slot else { throw unsupported("procedure slot '\(variable.declaration.name)'") }
                return try procedureSlot(slot, in: frames[...], type: type, member: member)
            }
            let cases = try reached.map { "case .location\($0.location.ordinal): return \(try value($0.frames))" }
            let chosen = """
                (try { () throws -> \(try swiftType(type)) in
                    switch \(destination) {
                    \(cases.joined(separator: "\n"))
                    default: return \(try value([]))
                    }
                }())
                """
            if let entry {
                let current: String
                if let storage {
                    guard let field = storage[variable.id] else { throw unsupported("a missing family procedure field") }
                    current = field
                } else {
                    current = "state." + self.variable(variable.id)
                }
                values[variable.id] = "SwiftTLA._nativeFunctionUpdated(\(current), at: \(entry), to: \(chosen))"
            } else {
                values[variable.id] = chosen
            }
        }
        return values
    }

    /// The procedure stack with `frames`, the newest first, as a sequence of frame records of type `type`.
    private func procedureStack(
        _ frames: [ProcedureFrame], slots: [String: Int],
        type: CompiledValueType, done: ControlLocationID?, member: String?, process: Int
    ) throws -> String {
        guard case .array(let record) = type, let fields = record.recordFields else { throw unsupported("procedure stack type") }
        if frames.isEmpty { return "\(try swiftType(type))()" }
        let records = try frames.enumerated().map { depth, frame in
            let arguments = try fields.enumerated().map { index, field -> String in
                switch field.name {
                case CompilerControlSymbol.procedure.rawValue:
                    return try fieldLiteralArgument(.string(frame.procedure), as: field.type, type: record, index: index)
                case CompilerControlSymbol.programCounter.rawValue:
                    let target = try frame.resume.map { try location(ofTurn: .init(process: process, index: $0)) } ?? done
                    guard let target else { throw unsupported("a procedure frame that returns to no location") }
                    return try fieldLiteralArgument(.controlLocation(target), as: field.type, type: record, index: index)
                default:
                    guard let slot = slots[field.name] else { throw unsupported("procedure frame field '\(field.name)'") }
                    let value = try procedureSlot(slot, in: frames.dropFirst(depth + 1), type: field.type, member: member)
                    return fieldArgument(value, type: record, index: index)
                }
            }
            return "\(try swiftType(record))(\(arguments.joined(separator: ", ")))"
        }
        return "[\(records.joined(separator: ", "))]"
    }

    /// Whether the method of `action` can ask `isEnabled(.action(...))`. A sibling can keep a turn's body unresolved.
    func asksEnabledness(_ action: ActionID) -> Bool {
        // A suspended call can have no local body. Only a query bound on the
        // complete holder can require the owner's entry observation.
        if model.directOwner && !ownerQueries { return false }
        let turn = authoredMethod(of: action)?.turn.map { authoredProcesses[$0.process].turns[$0.index] }
        return turn?.asksEnabledness == true || program.behavior.enabledActionDependencies[action]?.isEmpty == false
    }

    /// Opens the scope in which the author's step gets the machine's answers for the state the step starts from.
    private func enablednessScope(configurationArguments: String) -> String {
        "try SwiftTLA._withAuthoredEnabledness({ (_action: Action) in "
            + "try Self(execution: state\(configurationArguments)).isEnabled(_action) }) {"
    }

    func withEnabledness(_ read: String, configurationArguments: String) -> String {
        "\(enablednessScope(configurationArguments: configurationArguments)) \(read) }"
    }

    /// The step of `action` as one call of the author's method on a copy of the author's struct.
    mutating func authoredStepBody(_ action: CompiledAction, configurationArguments: String) throws -> String? {
        guard let (name, labels, place) = authoredMethod(of: action.id) else { return nil }
        let turn = place.map { authoredProcesses[$0.process].turns[$0.index] }
        let arguments = turn != nil ? "" : zip(labels, action.bindings).map { label, binding in
            let value = binder(binding.binder)
            return label.map { "\($0): \(value)" } ?? value
        }.joined(separator: ", ")
        // `_loaded` holds the state loaded once into the author's struct, which the caller passes.
        let fields = model.api.variables.map { "\($0.argumentLabel): _next.\($0.swiftIdentifier)" }.joined(separator: ", ")
        // What the successor snapshot holds for each variable outside State.
        var kept: [VariableID: String] = [:]
        // The requests a run made through `effects` become the state's list of requests, as the machine stores them.
        let effects = program.layout.variables.first { $0.declaration.name == TransitionEffectCall.root }
        // A finished process's own step changes nothing, so it keeps the requests of the step before it.
        if let effects { kept[effects.id] = action.isTermination ? "state." + variable(effects.id) : "_effects" }
        for plan in authoredProcesses.compactMap(\.plan) {
            for field in program.layout.variables where plan.locals.contains(where: { $0.storageName == field.declaration.name }) {
                kept[field.id] = "state." + variable(field.id)
            }
            if let waitingName = plan.waitingStorageName,
               let waiting = program.layout.variables.first(where: { $0.declaration.name == waitingName }) {
                kept[waiting.id] = "state." + variable(waiting.id)
            }
        }
        // A turn runs only where its process stands at it, then follows the gate's checked continuation.
        var entry = "", destination = "", call = "try SwiftTLA._authoredStep($0.`\(name)`(\(arguments)))"
        var pends = false
        let reply = returnsValue(name)
        if reply {
            entry = "var _reply: SwiftTLA.TransitionEffectObservation?"
            call = "_reply = try SwiftTLA._linkedResult($0.`\(name)`(\(arguments)), operation: \(String(reflecting: action.renderedName)))"
        }
        let counters = authoredProcesses.indices.compactMap { ordinal in counter(of: ordinal).map { (ordinal, $0) } }
        if !counters.isEmpty {
            for (ordinal, counter) in counters {
                let process = authoredProcesses[ordinal]
                let slot = "state." + variable(counter.id)
                if let turn, let place, place.process == ordinal {
                    let here = "_ControlLocation.location\(try location(ofTurn: place).ordinal)"
                    guard action.bindings.count == (process.family == nil ? 0 : 1) else {
                        throw unsupported("a process turn without its checked family binding")
                    }
                    let binding = action.bindings.first?.binder
                    let key = try processKey(binding, for: counter.id)
                    let standing = key.map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(slot)))" } ?? slot
                    entry = """
                        guard SwiftTLA._nativeEqual(\(standing), \(here)) else {
                            SwiftTLA._noteRefusal("The process is not at this step")
                            return
                        }
                        """
                    let step = try checkedTurn(turn, process: ordinal, binding: binding, here: here, kept: &kept)
                    entry += "\n" + step.entry
                    call = step.call
                    destination = step.destination
                    pends = step.pends
                    kept[counter.id] = key.map { "SwiftTLA._nativeFunctionUpdated(\(slot), at: \($0), to: _to)" } ?? "_to"
                    // The procedure stack and the parameter slots follow the location the turn leads to.
                    if let slots = process.procedureSlots {
                        kept.merge(try procedureVariables(slots, process: ordinal, destination: "_to", binding: binding)) { $1 }
                    }
                } else {
                    kept[counter.id] = slot
                    // A step that is no turn of the process leaves its calls as they are.
                    if let slots = process.procedureSlots {
                        for variable in program.layout.variables where variable.declaration.origin == .procedureStack
                            || (variable.declaration.origin == .compiler && slots[variable.declaration.name] != nil) {
                            kept[variable.id] = "state." + self.variable(variable.id)
                        }
                    }
                }
            }
        } else if let turn, turn.resultKind == .progressUnit {
            // A one-step endless loop has the same destination for pending and completed.
            // Keep the writes from either result even when the counter is omitted.
            entry += (entry.isEmpty ? "" : "\n") + "var _turn = SwiftTLA.Progress<\(turn.payload ?? "Void")>.pending"
            call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`())"
            pends = true
        }
        // Every step runs under the check's record of its asserts; a turn's claims know its own.
        var assertion = ""
        if turn != nil, let place, turnAsserts(place) { assertion = "sites: \(assertionSites(place)), " }
        let hidden = try program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map { field in
            guard let value = kept[field.id] else { throw unsupported("state outside State in a machine that runs the author's methods") }
            return ", \(variable(field.id)): \(value)"
        }.joined()
        let successor = "Snapshot(state: State(\(fields))\(hidden))"
        // A pending turn that changes nothing is no step: the process waits (`ProcessReader.pendingWaits` in the export).
        // Its outputs are a change; the requests the state kept from the step before are not.
        var waits = ""
        if pends {
            var same = ["candidate.state == state.state"]
            for field in program.layout.variables where stateMemberNames[field.id] == nil {
                if field.id == effects?.id {
                    same.append("_effects.isEmpty")
                } else {
                    same.append("candidate.\(variable(field.id)) == state.\(variable(field.id))")
                }
            }
            if let effects, stateMemberNames[effects.id] != nil { throw unsupported("requests kept in State") }
            waits = "\nif case .pending = _turn, \(same.joined(separator: ", ")) { return }"
        }
        let visited = reply ? "candidate, _reply" : "candidate, nil"
        let visitor = effects == nil ? ") { _next in" : """
            , said: { SwiftTLA._takeSaid(&$0) }, effects: { _next, _effects in
            """
        // A method that asks `isEnabled(.action(...))` gets the machine's answer for the state the step starts from.
        let asks = asksEnabledness(action.id) || (reply && model.surface.authoredStruct?.needsReplyContext == true)
        let opening = asks ? [enablednessScope(configurationArguments: configurationArguments)] : []
        return """
        \(entry)
        let _model = try _loaded.get()
        \(opening.joined(separator: "\n"))
        try SwiftTLA._forEachAuthoredSuccessor(of: _model, \(assertion){ \(call) }\(visitor)
            \(destination)
            let candidate = \(successor)\(waits)
            try visit(\(visited))
        }\(effects == nil ? "" : ")")
        \(opening.map { _ in "}" }.joined(separator: "\n"))
        """
    }

    mutating func successorFunction(_ action: CompiledAction, configurationParameters: String, configurationArguments: String) throws -> DeclSyntax {
        let parameters = try action.bindings.map { binding in
            "\(binder(binding.binder)): \(try swiftType(program.bindingTypes[binding.binder]!))"
        }.joined(separator: ", ")
        guard let body = try authoredStepBody(action, configurationArguments: configurationArguments) else {
            throw unsupported("action '\(action.renderedName)' without an authored method")
        }
        // The author's step reads the struct its caller loaded once for the state.
        let start = "from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters), model _loaded: \(loadedModelType)"
        return DeclSyntax(stringLiteral: """
        private static func _visitSuccessors\(action.id.ordinal)(\(start),
                                                      _ visit: (Snapshot, SwiftTLA.TransitionEffectObservation?) throws -> Void) throws {
            \(body)
        }
        """)
    }

    mutating func dispatchDeclarations(configurationArguments: String, domains: inout [DeclSyntax]) throws -> [DeclSyntax] {
        let modeledCases = Set(model.api.actions.map(\.swiftIdentifier))
        let hasUnmodeledCases = model.surface.actionCases.values.contains { !modeledCases.contains($0.identifier) }
        guard !model.api.actions.isEmpty else {
            let unmodeled = #" throw GeneratedMachineError.noMatchingSuccessor(reason: "\(action) has no step in this model") "#
            let formalBody = hasUnmodeledCases ? unmodeled : ""
            return try nativeDeclarations("""
            public func actionCandidates() throws -> [Action] { [] }
            public func enabledActions() throws -> [Action] { [] }
            public func visitOutcomes(for selected: Action?, _ visit: (SwiftTLA.MachineOutcome<Self>) throws -> \(nativeBoolType)) throws {}
            public func formalCall(for action: Action) throws -> FormalActionCall {\(formalBody)}
            """)
        }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        var visitorCases: [String] = []
        // The in-place input (`_heldApply`, a holder's `_apply`) calls the author's method with the sent arguments, so it
        // asks the same `@In` membership as the visitor first: the app takes no input the check would refuse.
        var admitCases: [String] = []
        var replyCases: [String] = []
        var sentByHolderCases: [String] = []
        var formalCases: [String] = []
        var recordedCases: [(name: String, body: String)] = []
        var labelCases: [String] = []
        var candidateEnumeration: [String] = []
        // Whether a candidate loop reads an `@In` domain from the author's struct.
        var candidatesLoadModel = false
        for api in model.api.actions {
            let action = program[api.compiledAction]
            var pattern: [String] = []
            var admitPattern: [String] = []
            var checks: [String] = []
            var invocation: [String] = []
            var actionArguments: [String] = []
            var formalArguments: [String] = []
            var recordedArguments: [String] = []
            var loops = ""
            var closing = ""
            var loadsModel = false
            for binding in action.bindings {
                let apiBinding = api[binding.binder]
                let name = binder(binding.binder)
                let type = program.bindingTypes[binding.binder]!
                if apiBinding.isPublic {
                    pattern.append("\(apiBinding.argumentPrefix)let \(name)")
                    actionArguments.append("\(apiBinding.argumentPrefix)\(name)")
                    recordedArguments.append("\(apiBinding.argumentPrefix)try call._recordedArgument(\(formalArguments.count))")
                    formalArguments.append(try formalValue(name, type: type))
                    // The author's struct holds the state: the domain is the author's expression evaluated on it, in the
                    // order the machine offers values, and a sent argument is a member when the values contain it.
                    let authored = try authoredDomain(binding, of: action, loaded: "_model")
                    loadsModel = loadsModel || authored.readsModel
                    if let membership = authored.membership {
                        let check = membership(name)
                        admitPattern.append("\(apiBinding.argumentPrefix)let \(name)")
                        checks.append("""
                        guard \(check) else {
                            SwiftTLA._noteRefusal("\(program.binderNames[binding.binder]!) is not one of its @In values")
                            return false
                        }
                        """)
                    } else {
                        admitPattern.append("\(apiBinding.argumentPrefix)_")
                    }
                    invocation.append("\(name): \(name)")
                    loops += "for \(name) in \(authored.values) {\n"
                    closing += "}\n"
                } else {
                    guard let members = binding.literalMembers, members.count == 1, let value = members.first else {
                        throw unsupported("a hidden action argument requires a literal singleton domain")
                    }
                    invocation.append("\(name): \(try literal(value, as: type))")
                    formalArguments.append(try formalLiteral(value))
                }
            }
            let label = ".\(api.swiftIdentifier)" + (pattern.isEmpty ? "" : "(\(pattern.joined(separator: ", ")))")
            if !checks.isEmpty {
                // Load only for the selected action's state-dependent domains. In particular a finite
                // argument can refuse before the visitor needs a projection of the execution.
                if loadsModel {
                    candidatesLoadModel = true
                    checks.insert("let _model = try _load()", at: 0)
                }
                let match = ".\(api.swiftIdentifier)(\(admitPattern.joined(separator: ", ")))"
                admitCases.append("case \(match):\n\(checks.joined(separator: "\n"))\nreturn true")
            }
            let formalName = action.renderedName
            let arguments = recordedArguments.isEmpty ? "" : "(" + recordedArguments.joined(separator: ", ") + ")"
            let selection = "case \(String(reflecting: formalName)) where call.arguments.count == \(formalArguments.count):"
            recordedCases.append((formalName, selection + " return .\(api.swiftIdentifier)\(arguments)"))
            formalCases.append("case \(label): return FormalActionCall(name: \(String(reflecting: formalName)), arguments: [\(formalArguments.joined(separator: ", "))])")
            let labels = action.bindings.map { String(reflecting: program.binderNames[$0.binder] ?? "") }
            labelCases.append("case .\(api.swiftIdentifier): [\(labels.joined(separator: ", "))]")
            let visitorArguments = invocation.isEmpty ? "" : ", " + invocation.joined(separator: ", ")
            let visitorStart = "_execution\(visitorArguments)\(configurationArguments), model: _loaded"
            if let method = authoredMethod(of: action.id)?.name, model.surface.authoredStruct?.actions[method]?.resultType != nil {
                replyCases.append("if case .\(api.swiftIdentifier) = action { return true }")
            }
            if let method = authoredMethod(of: action.id)?.name, model.surface.authoredStruct?.actions[method]?.sentByHolder.isEmpty == false {
                sentByHolderCases.append("case .\(api.swiftIdentifier): return true")
            }
            visitorCases.append("""
            case \(label):
                return try Self._visitSuccessors\(action.id.ordinal)(from: \(visitorStart), visit)
            """)
            let actionValue = ".\(api.swiftIdentifier)" + (actionArguments.isEmpty ? "" : "(\(actionArguments.joined(separator: ", ")))")
            candidateEnumeration.append("do {\n" + loops + "try visit(\(actionValue))\n" + closing + "}\n")
        }
        let frequencies = Dictionary(grouping: recordedCases, by: \.name)
        let uniqueCalls = recordedCases.filter { frequencies[$0.name]?.count == 1 }.map(\.body)
        // A machine whose steps or candidates read the author's struct loads it once for each state it walks and hands it to
        // each action.
        let routesModel = candidatesLoadModel || model.api.actions.contains { authoredMethod(of: $0.compiledAction) != nil }
        let routedModel = routesModel ? "model _loaded: \(loadedModelType), " : ""
        let freshModel = routesModel ? "model: _loadedModel(), " : ""
        let walkedModel = routesModel ? "model: _loaded, " : ""
        let loadedModelFunction = (routesModel ? """
        private func _loadedModel() -> \(loadedModelType) {
            SwiftTLA._authoredLoad { try Self._authoredModel(_execution\(configurationArguments)) }
        }
        """ : "") + (sentByHolderCases.isEmpty ? "" : """

        /// Whether `action` takes a value only the model's holder sends: refused when sent from outside a holder.
        @_documentation(visibility: internal)
        public static func _sentByHolder(_ action: Action) -> \(nativeBoolType) {
            switch action {
            \((sentByHolderCases + (sentByHolderCases.count == model.api.actions.count && !hasUnmodeledCases ? [] : ["default: return false"]))
                .joined(separator: "\n"))
            }
        }
        """)
        if hasUnmodeledCases {
            formalCases.append(#"default: throw GeneratedMachineError.noMatchingSuccessor(reason: "\(action) has no step in this model")"#)
            labelCases.append("default: []")
            visitorCases.append("default: return")
        }
        let formalForwarder = model.supportsPublicActions ? """
            try Self._formalCall(for: action)
        }
        fileprivate static func _formalCall(for action: Action) throws -> FormalActionCall {
        """ : ""
        let effects = program.layout.variables.contains { $0.declaration.name == TransitionEffectCall.root }
            ? "Self._effectObservations(in: execution)" : "[]"
        let replyTransport = hasReplies && model.isSystemMember ? """
        public static var _hasReplies: Bool { true }
        public static func _hasReply(_ action: Action) -> Bool {
            \(replyCases.joined(separator: "\n"))
            return false
        }
        """ : ""
        let input = model.surface.isOwnPart ? model.inputActionType : "Action"
        let admission = admitCases.isEmpty ? "" :
            "guard try \(admissionOwner)._admits(action, on: _loaded.get()) else { return }\n            "
        if !admitCases.isEmpty, hasUnmodeledCases || admitCases.count < model.api.actions.count {
            admitCases.append("default: return true")
        }
        let allowed = admitCases.isEmpty ? "true" : """
            switch _input {
            \(admitCases.joined(separator: "\n"))
            }
            """
        domains += try nativeDeclarations("""
        /// The checker supplies a lazy projection. Live calls supply the actual value.
        @_documentation(visibility: internal)
        public static func _admits(_ _input: \(input),
                                    on _load: @autoclosure () throws -> \(model.typeName)) rethrows -> \(nativeBoolType) {
            \(allowed)
        }
        fileprivate static func _visitActionCandidates(\(routedModel)_ visit: (\(input)) throws -> Void) throws {
            \(candidatesLoadModel ? "let _model = try _loaded.get()" : "")
            \(candidateEnumeration.joined(separator: "\n"))
        }
        """)
        if model.directOwner {
            domains += try fragments.declarations("""
            fileprivate static func _formalCall(for action: Action) throws -> SwiftTLA.FormalActionCall {
                switch action {
                \(formalCases.joined(separator: "\n"))
                }
            }
            fileprivate static func _systemFormalLabels(for action: Action) -> [SwiftTLA.TLAValue.StringLiteralType] {
                switch action {
                \(labelCases.joined(separator: "\n"))
                }
            }
            \(replyTransport)
            """)
            return []
        }
        let declarations = try fragments.declarations("""
        @_documentation(visibility: internal)
        public func _recordedAction(_ call: SwiftTLA.FormalActionCall) throws -> Action? {
            switch call.name {
            \(uniqueCalls.joined(separator: "\n"))
            default: return nil
            }
        }
        public func formalCall(for action: Action) throws -> FormalActionCall {
            \(formalForwarder)
            switch action {
                \(formalCases.joined(separator: "\n"))
            }
        }
        \(model.supportsPublicActions && !labelCases.isEmpty ? """
        /// The names of each action's arguments, in the order of `_formalCall`'s: a message that calls the action
        /// writes them as a record (`_LinkedFormal.message`).
        @_documentation(visibility: internal)
        public static func _systemFormalLabels(for action: Action) -> [SwiftTLA.TLAValue.StringLiteralType] {
            switch action {
            \(labelCases.joined(separator: "\n"))
            }
        }
        """ : "")
        \(loadedModelFunction)
        \(replyTransport)
        private func _visitOutcomes(for action: Action, \(routedModel)
                                    _ visit: (Snapshot, SwiftTLA.TransitionEffectObservation?) throws -> Void) throws {
            \(admission)switch action {
                \(visitorCases.joined(separator: "\n"))
            }
        }
        public func isEnabled(_ action: Action) throws -> \(nativeBoolType) {
            try SwiftTLA._nativeSendIsEnabled(_sendOutcome(for: action))
        }
        public func actionCandidates() throws -> [Action] {
            var result: [Action] = []
            try \(admissionOwner)._visitActionCandidates(\(routesModel ? "model: _loadedModel()" : "")) { SwiftTLA._appendNativeOutcome(&result, $0) }
            return result
        }
        public func visitOutcomes(for selected: Action?, _ visit: (SwiftTLA.MachineOutcome<Self>) throws -> \(nativeBoolType)) throws {
            \(routesModel ? "let _loaded = _loadedModel()" : "")
            do {
                func _visitAction(_ action: Action) throws {
                    guard try visit(.attempt(action)) else { throw _StopSuccessorTraversal() }
                    var callbackFailed = false
                    do {
                        try _visitOutcomes(for: action, \(walkedModel){ execution, reply in
                            let next = Self(execution: execution\(configurationArguments))
                            let branch = SwiftTLA.NativeBranchYield(arm: nil)
                            do {
                                guard try visit(.step(.init(action: action, successor: next, outputs: \(effects),
                                    reply: reply, branch: branch))) else {
                                    throw _StopSuccessorTraversal()
                                }
                            } catch {
                                callbackFailed = true
                                throw error
                            }
                        })
                    } catch let reason as NativeMachineEvaluationError where !callbackFailed && SwiftTLA._nativeIsModelEvaluationFailure(reason) {
                        throw MachineActionEvaluationFailure(action: action, reason: reason)
                    }
                }
                if let selected { try _visitAction(selected) }
                else { try \(admissionOwner)._visitActionCandidates(\(walkedModel)_visitAction) }
            } catch is _StopSuccessorTraversal {}
        }
        public func enabledActions() throws -> [Action] {
            try SwiftTLA._nativeFilter(actionCandidates()) { try isEnabled($0) }
        }
        private func _sendOutcome(for action: Action) throws -> SwiftTLA._NativeSendOutcome<Snapshot> {
            try SwiftTLA._nativeCollectSendOutcome { visit in
                try _visitOutcomes(for: action, \(freshModel){ execution, reply in
                    visit(execution, reply)
                })
            }
        }
        private mutating func _applySelected(_ action: Action) throws {
            let next = try SwiftTLA._nativeSelectedSendOutcome(_sendOutcome(for: action))
            _execution = next
        }
        """)
        return declarations
    }

    mutating func propertyDeclarations(configurationParameters: String) throws -> [DeclSyntax] {
        let set = swiftCollectionName("Set")
        let checking = "checking: \(set)<Property> = \(set)(Property.allCases)"
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let arguments = machineArguments.isEmpty ? "" : ", " + machineArguments
        var declarations: [DeclSyntax] = []
        var checks: [String] = []
        declarations += try fragments.declarations("public static var checksDeadlock: \(nativeBoolType) { \(program.behavior.checkDeadlock) }")
        if !authoredProcesses.isEmpty {
            declarations += try fragments.declarations("public static var hasProcess: \(nativeBoolType) { true }")
            // A stop is a finding only while some process has not finished.
            let unfinished = authoredProcesses.indices.map { ordinal -> String in
                let process = authoredProcesses[ordinal]
                if let counter = counter(of: ordinal), let done = model.finishedLocations[ordinal] {
                    let slot = "_execution." + variable(counter.id)
                    let finished = "_ControlLocation.location\(done.id.ordinal)"
                    return process.family != nil ? "\(slot).values.contains { $0 != \(finished) }" : "\(slot) != \(finished)"
                } else if let counter = counter(of: ordinal), process.family != nil {
                    return "!_execution.\(variable(counter.id)).isEmpty"
                }
                return "true"
            }.joined(separator: " || ")
            declarations += try fragments.declarations("""
                @_documentation(visibility: internal)
                public var _hasUnfinishedProcess: \(nativeBoolType) { \(unfinished) }
                """)
        }
        let constraints = model.surface.authoredStruct?.constraints ?? []
        let transitions = model.surface.authoredStruct?.actionConstraints ?? []
        func matches(_ clauses: [CompiledClause], _ names: [(formalName: String, swiftName: String)]) -> Bool {
            clauses.elementsEqual(names) { $0.body.matches(swift: $1.swiftName, formal: $1.formalName) }
        }
        guard matches(program.behavior.constraints, constraints), matches(program.behavior.actionConstraints, transitions) else {
            throw unsupported("the checked constraints do not match the model's declarations")
        }
        declarations += try fragments.declarations("public static var hasActionConstraint: \(nativeBoolType) { \(!transitions.isEmpty) }")
        for (clauses, property) in [(constraints, "stateConstraintNames"), (transitions, "actionConstraintNames")] where !clauses.isEmpty {
            let list = clauses.map { String(reflecting: $0.formalName) }.joined(separator: ", ")
            declarations += try fragments.declarations("public static var \(property): [\(nativeStringType)] { [\(list)] }")
        }
        if !constraints.isEmpty {
            let read = constraints.map { "_model.`\($0.swiftName)`" }.joined(separator: " && ")
            let needsInputs = model.surface.authoredStruct?.constraintInputs.isEmpty == false
                || program.behavior.constraints.contains { $0.loweredQuery?.enabledActions.isEmpty == false }
            let body = authoredModelRead(read, needsEnabledness: needsInputs, configurationArguments: arguments)
            declarations += try fragments.declarations("""
            public static var hasStateConstraintForReport: \(nativeBoolType)? { true }
            private static func _constraintHolds(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(body)
            }
            public func satisfiesStateConstraint() throws -> \(nativeBoolType) {
                try Self._constraintHolds(in: _execution\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("public func satisfiesStateConstraint() throws -> \(nativeBoolType) { true }")
        }
        if !transitions.isEmpty {
            let read = transitions.map { "_model.`\($0.swiftName)`(next: _next)" }.joined(separator: " && ")
            let needsInputs = model.surface.authoredStruct?.transitionInputs.isEmpty == false
                || program.behavior.actionConstraints.contains { $0.loweredQuery?.enabledActions.isEmpty == false }
            let value = authoredModelValue(read, needsEnabledness: needsInputs, machine: "self")
            declarations += try fragments.declarations("""
            public func satisfiesActionConstraint(to successor: Self) throws -> \(nativeBoolType) {
                let _model = try Self._authoredModel(_execution\(arguments))
                let _next = try Self._authoredModel(successor._execution\(arguments))
                return \(value)
            }
            """)
        } else {
            declarations += try fragments.declarations("""
            public func satisfiesActionConstraint(to successor: Self) throws -> \(nativeBoolType) { true }
            """)
        }
        var readsInvariantGetter = false
        for invariant in program.behavior.invariants {
            let ordinal = invariant.id.ordinal
            let call: String
            // An assertion belongs to the point inside a step where it was written.
            // Unlike an @Invariant, it has no getter on the author's struct.
            let layout = program.layout.stateProperties[ordinal]
            if layout.reference == nil, let declaration = try turnAssertion(named: invariant.name, function: "_assertion\(ordinal)",
                configurationParameters: configurationParameters, configurationArguments: arguments) {
                declarations += try fragments.declarations(declaration)
                call = "_assertion\(ordinal)(in: _execution\(arguments))"
            } else if layout.reference == nil, CompilerAssertionName.contains(invariant.name) {
                guard let query = invariant.loweredQuery else { throw unsupported("missing assertion body") }
                let body = try projectingStateOnce { emitter in try emitter.expression(query.expression) }
                declarations += try fragments.declarations("""
                private static func _assertion\(ordinal)(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                    \(body)
                }
                """)
                call = "_assertion\(ordinal)(in: _execution\(arguments))"
            } else {
                guard let claim = model.surface.authoredStruct?.invariants[layout.declaration.name],
                      invariant.body.matches(swift: claim.getter, formal: layout.declaration.name) else {
                    throw unsupported("the checked invariant claim \(invariant.name) has no Swift property")
                }
                let getter = "_model.`\(claim.getter)`"
                let value: String
                if !model.surface.isOwnPart, let query = claim.query, query.context != .machine {
                    declarations += try fragments.declarations("""
                    fileprivate static func _readInvariant\(ordinal)(_ _model: \(model.surface.typeName)) -> \(nativeBoolType) {
                        return \(getter)
                    }
                    """)
                    value = "Self._readInvariant\(ordinal)(_model)"
                } else {
                    let needsInputs = claim.enabledInputs?.isEmpty == false || invariant.loweredQuery?.enabledActions.isEmpty == false
                    value = authoredModelValue(getter, needsEnabledness: needsInputs, machine: "Self(execution: state\(arguments))")
                }
                declarations += try fragments.declarations("""
                private static func _invariant\(ordinal)(in state: Snapshot, model _model: \(model.surface.typeName),
                    atLevel level: \(nativeIntType)\(configurationParameters)) throws -> \(nativeBoolType) {
                    return \(value)
                }
                """)
                readsInvariantGetter = true
                call = "_invariant\(ordinal)(in: _execution, model: _loaded.get(), atLevel: level\(arguments))"
            }
            checks.append(
                "if SwiftTLA._nativeSetContains(checking, .\(propertyCases[invariant.id]!)), try !Self.\(call) "
                + "{ SwiftTLA._appendNativeOutcome(&result, .\(propertyCases[invariant.id]!)) }")
        }
        if readsInvariantGetter { checks.insert(loadedModel(of: "_execution", arguments), at: 0) }
        declarations += try fragments.declarations("""
        public static var invariantProperties: [Property] { [\(program.behavior.invariants.map { ".\(propertyCases[$0.id]!)" }.joined(separator: ", "))] }
        public func violatedInvariants(\(checking), atLevel level: \(nativeIntType)) throws -> [Property] {
            \(checks.isEmpty ? "return []" : "var result: [Property] = []\n" + checks.joined(separator: "\n") + "\nreturn result")
        }
        """)
        var reachabilityChecks: [String] = []
        for property in program.behavior.reachabilityProperties {
            let layout = program.layout.stateProperties[property.id.ordinal]
            guard let claim = model.surface.authoredStruct?.reachable[layout.declaration.name],
                  property.body.matches(swift: claim.getter, formal: layout.declaration.name) else {
                throw unsupported("the checked reachable claim \(property.name) has no Swift property")
            }
            let ordinal = property.id.ordinal
            let needsInputs = claim.enabledInputs?.isEmpty == false || property.loweredQuery?.enabledActions.isEmpty == false
            let value = authoredModelValue("_model.`\(claim.getter)`", needsEnabledness: needsInputs,
                machine: "Self(execution: state\(arguments))")
            declarations += try fragments.declarations("""
            private static func _reachable\(ordinal)(in state: Snapshot, model _model: \(model.surface.typeName)\(configurationParameters))
                throws -> \(nativeBoolType) {
                return \(value)
            }
            """)
            let call = "_reachable\(ordinal)(in: _execution, model: _loaded.get()\(arguments))"
            reachabilityChecks.append(
                "if SwiftTLA._nativeSetContains(checking, .\(propertyCases[property.id]!)), try Self.\(call) "
                + "{ SwiftTLA._appendNativeOutcome(&result, .\(propertyCases[property.id]!)) }")
        }
        if !reachabilityChecks.isEmpty { reachabilityChecks.insert(loadedModel(of: "_execution", arguments), at: 0) }
        declarations += try fragments.declarations("""
        public static var reachabilityProperties: [Property] { \
        [\(program.behavior.reachabilityProperties.map { ".\(propertyCases[$0.id]!)" }.joined(separator: ", "))] }
        public func matchedReachabilityProperties(\(checking)) throws -> [Property] {
            \(reachabilityChecks.isEmpty ? "return []" : "var result: [Property] = []\n" + reachabilityChecks.joined(separator: "\n") + "\nreturn result")
        }
        """)
        var temporalProperties: [String] = []
        var temporalIds: [String] = []
        let captures = machineCaptures.joined(separator: ", ")
        let captureList = captures.isEmpty ? "" : "[\(captures)] "
        for property in program.behavior.temporalProperties {
            // The machine checks the author's own property.
            let (declaration, check, ids) = try authoredTemporalProperty(property,
                configurationParameters: configurationParameters, arguments: arguments)
            declarations += try fragments.declarations(declaration)
            temporalProperties.append(check)
            if let ids { temporalIds.append(ids) }
        }
        let conditionType = "TemporalCondition<SwiftTLA._TemporalPredicate<Snapshot>>"
        let propertyBody = temporalProperties.isEmpty ? "return [:]" :
            "var result: [Property: \(conditionType)] = [:]\n" + temporalProperties.joined(separator: "\n") + "\nreturn result"
        let callable = "TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType)>"
        declarations += try fragments.declarations("""
        @_documentation(visibility: internal)
        public func _temporalBindings(\(checking)) throws -> [Property: \(conditionType)] {
            \(propertyBody)
        }

        public func temporalProperties(\(checking)) throws -> [Property: \(callable)] {
            try _temporalBindings(checking: checking).mapValues { $0._predicates() }
        }
        """)
        if !temporalIds.isEmpty {
            declarations += try fragments.declarations("""
            public func temporalPropertyIds(\(checking)) throws -> [Property: [\(nativeStringType)]] {
                var result: [Property: [\(nativeStringType)]] = [:]
                \(temporalIds.joined(separator: "\n"))
                return result
            }
            """)
        }
        declarations += try fairnessDeclarations(program.behavior.fairness,
            methodName: "fairnessConditions", suffix: "Default",
            configurationParameters: configurationParameters, arguments: arguments,
            captureList: captureList)
        // Clearing the requests the step before made is no move for fairness; making one is (`moves` in the export).
        if model.surface.authoredStruct != nil,
           let effects = program.layout.variables.first(where: { $0.declaration.name == TransitionEffectCall.root }),
           stateMemberNames[effects.id] == nil {
            var changed = ["before.state != after.state"]
            for field in program.layout.variables where stateMemberNames[field.id] == nil && field.id != effects.id {
                changed.append("before.\(variable(field.id)) != after.\(variable(field.id))")
            }
            changed.append("!after.\(variable(effects.id)).isEmpty")
            declarations += try fragments.declarations("""
            public static func _moves(from before: Snapshot, to after: Snapshot) -> \(nativeBoolType) {
                before != after && (\(changed.joined(separator: " || ")))
            }
            """)
        }
        for (index, profile) in program.behavior.fairnessProfiles.enumerated() {
            declarations += try fairnessDeclarations(profile.fairness,
                methodName: "_fairnessProfile\(index)Conditions", suffix: "Profile\(index)",
                configurationParameters: configurationParameters, arguments: arguments,
                captureList: captureList)
        }
        let assumptions = model.surface.authoredStruct?.assumptions ?? []
        guard program.behavior.assumptions.elementsEqual(assumptions, by: { $0.body.matches(swift: $1) }) else {
            throw unsupported("the checked assumptions do not match the model's declarations")
        }
        if !assumptions.isEmpty {
            let read = assumptions.map { "_model.`\($0)`" }.joined(separator: " && ")
            let body = authoredModelRead(read, needsEnabledness: false, configurationArguments: arguments)
            declarations += try fragments.declarations("""
            public static var _firstFixedAssumption: \(nativeStringType)? { \(String(reflecting: assumptions[0])) }
            private static func _assumptionsHold(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(body)
            }
            public func assumptionsHold() throws -> \(nativeBoolType) {
                try Self._assumptionsHold(in: _execution\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("""
            public static var _firstFixedAssumption: \(nativeStringType)? { nil }
            public func assumptionsHold() throws -> \(nativeBoolType) { true }
            """)
        }
        return declarations
    }

    private mutating func fairnessDeclarations(
        _ conditions: [CompiledFairnessCondition], methodName: String, suffix: String,
        configurationParameters: String, arguments: String, captureList: String
    ) throws -> [DeclSyntax] {
        let fragments = expressionFragments ?? NativeExpressionFragments()
        var declarations: [DeclSyntax] = []
        // A composed owner's predicates read the authored value itself. The
        // standalone emitter reads its snapshot. The checked action catalog,
        // binder loops, strengths and projection expressions are shared.
        let owner = readsOwnedValue
        let stateType = owner ? model.typeName : "Snapshot"
        let call = owner ? "Self._formalCall" : "formalCall"
        if owner, conditions.contains(where: { $0.preserved != nil && $0.projection == nil }) {
            // The unprojected move test for a preserving clause covers only
            // this role's variables, even when the same turn mutates a child.
            let moves = try program.layout.variables.map { field -> String in
                if field.declaration.name == TransitionEffectCall.root {
                    guard let said = heldControl(field, on: "after") else { throw unsupported("an unbound output field") }
                    return "!\(said).isEmpty"
                }
                return "\(try stateValue(field.id, prefix: "before.")) != \(try stateValue(field.id, prefix: "after."))"
            }
            declarations += try fragments.declarations("""
            private static func _moves(from before: Self, to after: Self) throws -> \(nativeBoolType) {
                \(moves.isEmpty ? "false" : moves.joined(separator: " || "))
            }
            """)
        }
        let states = "in state: \(stateType), nextState: \(stateType)\(configurationParameters)"
        var fairness: [String] = []
        var configuredFairness: [String] = []
        // Generated API actions retain the compiled catalog's order and IDs.
        let actions = model.api.actions
        for (index, condition) in conditions.enumerated() {
            let name: String
            let matcher: String
            let changes: String
            if condition.projection != nil || condition.preserved != nil {
                let (projections, (changed, preserved)) = try projectingTransitionOnce { emitter in
                    let changed = try condition.projection.map {
                        "\(try emitter.expression($0)) != \(try emitter.expression($0, state: "nextState."))"
                    } ?? (owner ? "try Self._moves(from: state, to: nextState)" : "Self._moves(from: state, to: nextState)")
                    let preserved = try condition.preserved.map {
                        "\(try emitter.expression($0)) == \(try emitter.expression($0, state: "nextState."))"
                    }
                    return (changed, preserved)
                }
                let result = preserved.map { "guard \(changed) else { return false }\nreturn \($0)" }
                    ?? (projections.isEmpty ? changed : "return " + changed)
                let body = (projections + [result]).joined(separator: "\n")
                let function = "_fairnessChanges\(suffix)_\(index)"
                declarations += try fragments.declarations("""
                private static func \(function)(\(states)) throws -> \(nativeBoolType) {
                    \(body)
                }
                """)
                changes = "{ \(captureList)state, nextState in try Self.\(function)(in: state, nextState: nextState\(arguments)) }"
            } else if case .action(let id) = condition.scope,
                      let place = authoredMethod(of: id)?.turn,
                      authoredProcesses[place.process].plan?.turns[place.index].isServiceReply == true {
                // Every taken alternative at this site consumes a reply, including
                // a typed error or a poll that returns to the same snapshot.
                changes = "{ _, _ in true }"
            } else {
                changes = "nil"
            }
            switch condition.scope {
            case .next:
                name = "Next"
                matcher = "{ _ in true }"
            case .action(let id):
                let action = actions[id.ordinal]
                name = program[id].renderedName
                matcher = "{ action in if case .\(action.swiftIdentifier) = action { return true }; return false }"
            case .actionGroup(let ids):
                name = ids.map { program[$0].renderedName }.joined(separator: " or ")
                let cases = ids.map { id -> String in
                    let action = actions[id.ordinal]
                    return "if case .\(action.swiftIdentifier) = action { return true }"
                }.joined(separator: "; ")
                matcher = "{ action in \(cases); return false }"
            case .actionCall(let call):
                let action = actions[call.action.ordinal]
                // The resolved call lists its arguments in the order of the action's parameters.
                let arguments = try zip(action.bindings, call.arguments).compactMap { binding, value -> String? in
                    guard binding.isPublic else { return nil }
                    return "\(binding.argumentPrefix)\(try literal(value, as: program.bindingTypes[binding.binder]!))"
                }
                let value = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                name = FormalActionCall(
                    name: program[call.action].renderedName,
                    arguments: try call.arguments.map { try $0.rendered(using: program.layout) }
                ).description
                matcher = "{ \(captureList)action in action == \(value) }"
            case .eachAction(let id):
                let action = actions[id.ordinal]
                let bindings = program[id].bindings
                var loops: [String] = []
                var arguments: [String] = []
                for binding in bindings {
                    loops.append("for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {")
                    let apiBinding = action[binding.binder]
                    if apiBinding.isPublic {
                        arguments.append("\(apiBinding.argumentPrefix)\(binder(binding.binder))")
                    }
                }
                let value = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                configuredFairness.append(loops.joined(separator: "\n") + "\n" + """
                let _action: Action = \(value)
                _fairness.append((name: try \(call)(for: _action).description,
                    isStrong: \(condition.isStrong), matches: { [ _action ] in $0 == _action }, changes: \(changes)))
                """ + String(repeating: "\n}", count: loops.count))
                continue
            case .eachActionGroup(let group):
                let catalog = program.behavior.actions
                let actor = catalog[group.population]
                let outer = binder(actor.binder)
                var members: [String] = []
                for member in group.members {
                    let action = actions[member.action.ordinal]
                    let values = [(member.actor, outer)] + member.suffix.map { ($0, binder(catalog[$0].binder)) }
                    let arguments = values.compactMap { slot, value -> String? in
                        let binding = action[catalog[slot].binder]
                        return binding.isPublic ? "\(binding.argumentPrefix)\(value)" : nil
                    }
                    let call = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                    var add = "_actions.append(\(call))"
                    for slot in member.suffix.reversed() {
                        let binding = catalog[slot]
                        let domain = try actionDomain(binding, state: "")
                        let order = try ordering(program.bindingTypes[binding.binder]!)
                        add = "for \(binder(binding.binder)) in (\(domain)).sorted(by: \(order)) {\n\(add)\n}"
                    }
                    let localActor = catalog[member.actor].binder
                    if !member.suffix.isEmpty, localActor != actor.binder {
                        let local = binder(localActor)
                        add = "do {\nlet \(local) = \(outer)\n_ = \(local)\n\(add)\n}"
                    }
                    members.append(add)
                }
                configuredFairness.append("""
                for \(outer) in \(try actionDomain(actor, state: "")) {
                    _ = \(outer)
                    var _actions: [Action] = []
                    \(members.joined(separator: "\n"))
                    _fairness.append((name: try _actions.map { try \(call)(for: $0).description }.joined(separator: " or "),
                        isStrong: \(condition.isStrong), matches: { [ _actions ] in _actions.contains($0) }, changes: \(changes)))
                }
                """)
                continue
            }
            fairness.append("(name: \(String(reflecting: name + (condition.projection == nil ? "" : " [projection \(index)]"))), isStrong: \(condition.isStrong), matches: \(matcher), changes: \(changes))")
        }
        let settings = owner && !program.layout.parameters.isEmpty
            ? "let configuration = \(SwiftBackend.systemSpecificationName)._refinementConfiguration(of: self)\n_ = configuration\n" : ""
        let conditionType = owner ? "SwiftTLA.MachineFairnessCondition<\(stateType), Action>" : "MachineFairnessCondition<Snapshot, Action>"
        declarations += try fragments.declarations("""
        \(methodName == "fairnessConditions" ? "public" : "fileprivate") func \(methodName)() throws -> [\(conditionType)] {
            \(settings)\(configuredFairness.isEmpty ? "let" : "var") _fairness: [\(conditionType)] = [\(fairness.joined(separator: ",\n"))]
            \(configuredFairness.joined(separator: "\n"))
            return _fairness.sorted { $0.name < $1.name }
        }
        """)
        return declarations
    }

}

// Parse the control structure separately so each already parsed operand is installed exactly once.
final class NativeExpressionFragments: SyntaxRewriter {
    private var operands: [String: ExprSyntax] = [:]
    private var pending: [(name: String, source: String)] = []

    func insert(_ operand: ExprSyntax) -> String {
        let name = "_swiftTLA_operand_\(operands.count + pending.count)"
        operands[name] = operand
        return "#\(name)()"
    }

    // Children are registered before their parents. Parse after expression emission unwinds.
    func insert(_ source: String) -> String {
        let name = "_swiftTLA_operand_\(operands.count + pending.count)"
        pending.append((name, source))
        return "#\(name)()"
    }

    private func fill<Node: SyntaxProtocol>(_ node: Node) -> Node {
        operands.isEmpty ? node : rewrite(node).cast(Node.self)
    }

    func assemble<Node: SyntaxProtocol>(_ node: Node) -> Node {
        for entry in pending {
            operands[entry.name] = fill(Self.parse(entry.source))
        }
        pending.removeAll(keepingCapacity: true)
        return fill(node)
    }

    static func parse(_ source: String, fragments: NativeExpressionFragments? = nil) -> ExprSyntax {
        var parser = Parser(source, maximumNestingLevel: 256)
        let parsed = ExprSyntax.parse(from: &parser)
        return fragments?.assemble(parsed) ?? parsed
    }

    func declarations(_ source: String) throws -> [DeclSyntax] {
        try nativeDeclarations(source).map(assemble)
    }

    func statements(_ source: String) -> CodeBlockItemListSyntax {
        var parser = Parser(source, maximumNestingLevel: 256)
        return assemble(SourceFileSyntax.parse(from: &parser).statements)
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> ExprSyntax {
        guard let operand = operands[node.macroName.text] else { return super.visit(node) }
        return operand.with(\.leadingTrivia, node.leadingTrivia + operand.leadingTrivia)
            .with(\.trailingTrivia, operand.trailingTrivia + node.trailingTrivia)
    }
}

extension SwiftEmitter {
    /// The actions the machine implements: its public actions, and those whose enabledness it reads.
    var emittedActions: [CompiledAction] {
        let ids = Set(model.api.actions.map(\.compiledAction)).union(enabledActionIDs)
        return program.behavior.actions.filter { ids.contains($0.id) }
    }
}

func nativeDeclarations(_ source: String) throws -> [DeclSyntax] {
    var parser = Parser(source, maximumNestingLevel: 256)
    let parsed = SourceFileSyntax.parse(from: &parser)
    guard !parsed.hasMaximumNestingLevelOverflow else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.declaration", expected: "generated Swift within 256 nesting levels",
            actual: "parser nesting limit exceeded",
            nextSafeAction: "Report this native code generation failure."
        )
    }
    return try parsed.statements.map { statement in
        guard let declaration = statement.item.as(DeclSyntax.self) else {
            throw CompilationDiagnostic(
                code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.declaration", expected: "a generated Swift declaration",
                actual: statement.description,
                nextSafeAction: "Report this native code generation failure."
            )
        }
        return declaration
    }
}
