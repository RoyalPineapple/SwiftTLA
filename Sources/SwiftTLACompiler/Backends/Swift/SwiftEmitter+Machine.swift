import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport

extension SwiftEmitter {
    var hasRandomSubsetInitializer: Bool {
        program.behavior.initializations.contains { initialization in
            guard case .memberOf(let expression) = initialization.initialization else { return false }
            if case .randomSubset = expression.computation.operation { return true }
            return false
        }
    }

    private var checksArrivalEvaluation: Bool {
        !program.behavior.actions.isEmpty && (program.behavior.constraint != nil
            || program.behavior.actionConstraint != nil || !program.behavior.invariants.isEmpty)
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
        let fields = try hiddenVariables.map {
            "let \(variable($0.id)): \(try swiftType(program.variableTypes[$0.id]!))"
        }.joined(separator: "\n")
        let registers = program.layout.checkingRegisters
        let arrivalEvaluation = if checksArrivalEvaluation {
            """
            \(registers.isEmpty ? "" : "public static var _recordsArrivalCheckingRegisters: \(nativeBoolType) { true }")
            public func _checkArrivalEvaluation(checking context: inout CheckingContext<CheckingRegisters>) throws {
                var probe: CheckingContext<CheckingRegisters>? = context
                defer { context = probe! }
                _ = try _visitSuccessors(checking: &probe) { _, _ in true }
            }
            """
        } else { "" }
        let registerNames = GeneratedMachineAPI.generatedIdentifiers(registers.map { $0.reference.name }, fallback: "register")
        let registerFields = try zip(registers, registerNames).map { register, name in
            "public var \(name): \(try swiftType(program.checkingRegisterTypes[register.id]!))"
        }.joined(separator: "\n")
        let registerInitializers = try zip(registers, registerNames).map { register, name in
            "\(name): \(try expression(program.behavior.checkingRegisterInitializations[register.id]!))"
        }.joined(separator: ", ")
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
        let snapshotState: String
        if model.fieldIdentityPlans.values.contains(where: { !$0.deferredCollectionWrites.isEmpty }) {
            // Deferred collection mutations require the actual buffer, with no second State retaining it on send.
            precondition(hiddenVariables.isEmpty)
            snapshotState = """
            fileprivate var _state: State
            public var state: State { _state }
            fileprivate init(state: State) { _state = state }
            """
        } else {
            snapshotState = "public let state: State"
        }
        var machineDeclarations = try nativeDeclarations("""
        public struct CheckingRegisters: Sendable {
            \(registerFields)
        }
        public func initialCheckingRegisters() throws -> CheckingRegisters {
            return CheckingRegisters(\(registerInitializers))
        }
        public func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                                    _ visit: (Action, Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var run: CheckingContext<CheckingRegisters>? = context
            defer { context = run! }
            return try _visitSuccessors(checking: &run, visit)
        }
        public func visitValidationOutcomes(checking context: inout CheckingContext<CheckingRegisters>,
                                            _ visit: (Action, Self) throws -> \(nativeBoolType),
                                            onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var run: CheckingContext<CheckingRegisters>? = context
            defer { context = run! }
            return try _visitSuccessors(checking: &run, visit, onEvaluationFailure: onEvaluationFailure)
        }
        \(arrivalEvaluation)
        public struct Snapshot: Hashable, Sendable {
            \(snapshotState)
            \(fields)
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

    mutating func machineMembers(nested: Bool = false) throws -> [DeclSyntax] {
        try verifyAuthoredRecordFields()
        var declarations = try machineBody(nested: nested)
        if !nested {
            declarations += actorMembers()
            if !program.layout.controlLocations.isEmpty {
                declarations += try nativeDeclarations("""
                @_documentation(visibility: internal)
                public enum _ControlLocation: \(nativeIntType), Hashable, Sendable {
                    \(program.layout.controlLocations.map { "case location\($0.id.ordinal) = \($0.id.ordinal)" }.joined(separator: "\n"))
                }
                """)
            }
            declarations += try valueTypeDeclarations()
            if model.isSystemMember { declarations += try systemMemberDeclarations() }
        }
        declarations += try sharedHelperDeclarations()
        return declarations
    }

    /// What a system needs to run this machine as a member: its step without the requests it made, which the system
    /// routes, its process turns, which are its inside steps, and the author's struct at its state, which the system's
    /// claims read.
    private func systemMemberDeclarations() throws -> [DeclSyntax] {
        let step: String
        let hidden = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
        let slot = hidden.first { $0.declaration.origin == .compiler && $0.declaration.name == TransitionEffectOperand.root }
        // Every other field outside State, such as where the process stands, stays as it is.
        let noRequests = hidden.map { ", \(variable($0.id)): " + ($0.id == slot?.id ? "[]" : "_execution.\(variable($0.id))") }
            .joined()
        if slot != nil {
            guard model.effectsType != nil else { throw unsupported("requests of a system member without effects") }
            step = "(Self(execution: Snapshot(state: _execution.state\(noRequests))), "
                + "try Self._effectObservations(in: _execution))"
        } else {
            step = "(self, [])"
        }
        let effects = model.effectsType ?? "SwiftTLA.NoWiredEffects"
        // A step of an own action of a model holding this one runs on this model's struct and stores it back. A model
        // with effects marks its requests with `_swiftTLARequester`, which its `effects` member passes on.
        let fields = model.api.variables.map { "\($0.argumentLabel): _model.\($0.swiftIdentifier)" }.joined(separator: ", ")
        let marking = model.effectsType == nil ? "" : "var _model = _model\n_model._swiftTLARequester = _requester\n"
        // One inside step for each turn of the process, in the order of its turns: each candidate of the turn's action.
        let turns = processTurnActions
        if let process = model.surface.authoredStruct?.process, turns.count != process.turns.count {
            throw unsupported("a process turn of a system member without its action")
        }
        let insideCases = turns.enumerated().map { index, action in
            "case \(index + 1): return try _systemTurnSteps { if case .\(action.swiftIdentifier) = $0 { true } else { false } }"
        }
        let inside = turns.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public static var _systemInsideStepCount: SwiftTLA.TLAValue.IntegerLiteralType { \(turns.count) }
            @_documentation(visibility: internal)
            public func _systemInsideSteps(_ number: SwiftTLA.TLAValue.IntegerLiteralType) throws
                -> [(action: Action, member: Self, requests: [SwiftTLA.TransitionEffectObservation])] {
                switch number {
                \(insideCases.joined(separator: "\n"))
                default: return []
                }
            }
            """
        return try nativeDeclarations("""
        public typealias SystemModel = \(model.typeName)
        public typealias SystemEffects = \(effects)
        \(try systemActionsSource())
        @_documentation(visibility: internal)
        public func _systemStep() throws -> (member: Self, requests: [SwiftTLA.TransitionEffectObservation]) {
            \(step)
        }
        \(inside)
        @_documentation(visibility: internal)
        public func _systemModel() throws -> \(model.typeName) {
            try Self._authoredModel(_execution)
        }
        @_documentation(visibility: internal)
        public func _systemStored(_ _model: \(model.typeName)) throws -> Self {
            Self(execution: Snapshot(state: State(\(fields))\(noRequests)))
        }
        @_documentation(visibility: internal)
        public static func _systemRequesting(_ _model: \(model.typeName), as _requester: SwiftTLA.TLAValue.IntegerLiteralType) -> \(model.typeName) {
            \(marking)return _model
        }
        """)
    }

    /// The model's actions, as a model holding it names them (`SystemMemberMachine.SystemActions`): a `SystemAction`
    /// for each action without arguments, and for each action with arguments a call type with the action's own labels
    /// and types, which a wired model holding the model lifts into its own `Action`, and a static name that a
    /// `Passthrough` line finds.
    private func systemActionsSource() throws -> String {
        var entries: [String] = [], names: [String] = [], calls: [String] = [], values: [String] = []
        // A turn of the process is no input: only the system takes it, as an inside step of the member.
        let turns = Set(processTurnActions.map(\.compiledAction))
        for api in model.api.actions where !turns.contains(api.compiledAction) {
            let name = api.swiftIdentifier
            let bindings = api.bindings.filter(\.isPublic)
            guard !bindings.isEmpty else {
                entries.append("public var \(name): SwiftTLA.SystemAction<Action> { .init(Action.\(name)) }")
                continue
            }
            let call = "_SystemCall_" + name.replacingOccurrences(of: "`", with: "")
            var parameters: [String] = [], arguments: [String] = [], types: [String] = [], reads: [String] = []
            for (position, binding) in bindings.enumerated() {
                let type = try swiftType(program.bindingTypes[binding.binder]!)
                parameters.append("\(binding.swiftIdentifier) _a\(position): \(type)")
                arguments.append("\(binding.argumentPrefix)_a\(position)")
                // A tuple of more than one value keeps the action's labels.
                let label = bindings.count == 1 || binding.swiftIdentifier == "_" ? "" : binding.swiftIdentifier + ": "
                types.append(label + type)
                reads.append(label + "SwiftTLA._systemDeliveryValue(_arguments, \(position))")
            }
            // The values of a message waiting for the action, as a wired model's `Delivery` holds them: the value itself
            // for one argument, a tuple for more.
            let tuple: ([String]) -> String = { $0.count == 1 ? $0[0] : "(" + $0.joined(separator: ", ") + ")" }
            values.append("""
            public typealias \(name) = \(tuple(types))
            public static func _decode_\(name.replacingOccurrences(of: "`", with: ""))(
                _ _arguments: [SwiftTLA.TransitionEffectObservation.Argument]
            ) throws -> \(name) {
                try \(tuple(reads))
            }
            """)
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

        /// The values of a message waiting for each action with arguments, and how a wired model holding this one reads
        /// them for its `pendingDeliveries`.
        public enum _DeliveryValues {
            \(values.joined(separator: "\n"))
        }
        """
    }

    /// The actions of the turns of the process, in the order of its turns: the inside steps of a member of a system.
    /// None for a model without a process.
    private var processTurnActions: [GeneratedMachineAPI.Action] {
        guard let process = model.surface.authoredStruct?.process else { return [] }
        return process.turns.compactMap { turn in
            model.api.actions.first { action in
                program[action.compiledAction].declaration.name == turn.action
                    || action.swiftIdentifier.replacingOccurrences(of: "`", with: "") == turn.name
            }
        }
    }

    private mutating func machineBody(nested: Bool) throws -> [DeclSyntax] {
        let configurationParameters = machineParameters
        let configurationArguments = machineArguments
        let appendedParameters = configurationParameters.isEmpty ? "" : ", \(configurationParameters)"
        let appendedArguments = configurationArguments.isEmpty ? "" : ", \(configurationArguments)"
        var declarations = try machineStateDeclarations(configurationParameters: configurationParameters,
            configurationArguments: configurationArguments)
        declarations += try formalProjectionDeclarations()
        declarations += try actionDeclarations()
        declarations += try branchLocationDeclarations()
        if needsUpdateType { declarations += try updateDeclarations() }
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
        // The step body of each action with one outcome at most: the checker, `send` and the run all take it.
        var bodies: [ActionID: StepBody] = [:]
        // An action that steps through the author's method has no generated step body.
        for action in emitted where authoredMethod(of: action.id) == nil {
            let implementation = try actionImplementation(action, configurationParameters: appendedParameters)
            declarations += implementation.declarations
            bodies[action.id] = implementation.body
        }
        declarations += try enabledDeclarations(configurationParameters: appendedParameters, configurationArguments: appendedArguments,
            bodies: bodies)
        try appendPublicActionMembers(to: &declarations, parameters: appendedParameters, arguments: appendedArguments,
            bodies: bodies)
        declarations += try propertyDeclarations(configurationParameters: appendedParameters)
        declarations += try refinementDeclarations(nested: nested)
        return declarations
    }

    private mutating func appendPublicActionMembers(
        to declarations: inout [DeclSyntax], parameters appendedParameters: String, arguments appendedArguments: String,
        bodies: [ActionID: StepBody]
    ) throws {
        let api = model.api
        let routesCommits = api.actions.contains { bodies[$0.compiledAction] != nil }
        for apiAction in api.actions {
            let action = program[apiAction.compiledAction]
            declarations.append(try successorFunction(action, api: apiAction, configurationParameters: appendedParameters,
                configurationArguments: appendedArguments, body: bodies[action.id]))
        }
        if let build = try authoredModelFunction(configurationParameters: appendedParameters) { declarations += try nativeDeclarations(build) }
        if let control = try authoredProcessDeclarations() { declarations += try nativeDeclarations(control) }
        declarations += try dispatchDeclarations(configurationArguments: appendedArguments, bodies: bodies)
        if !api.actions.isEmpty {
            declarations.append(DeclSyntax(stringLiteral: """
            /// Takes `action` as one step and nothing more: the step a check takes and a trace records. An
            /// application sends an input with `send(_:)`, which takes the inside steps after it too.
            public mutating func step(_ action: Action) throws {
                \(routesCommits ? "if try _commitSelected(action) { return }" : "")
                try _applySelected(action)
            }
            """))
            declarations += try runToCompletionDeclarations(bodies: bodies)
            if model.namespace { declarations += try liveMachineDeclarations() }
            // A machine outside a model's namespace keeps a one-step `send`: no application runs it.
            if !model.namespace {
                declarations.append("public mutating func send(_ action: Action) throws { try step(action) }")
            }
        }
        if let effects = model.effectsType {
            guard let slot = program.layout.variables.first(where: { $0.declaration.origin == .compiler &&
                $0.declaration.name == TransitionEffectOperand.root }),
                  case .array(let row) = program.variableTypes[slot.id] else {
                throw unsupported("missing transition effect observation")
            }
            guard case .tuple(let fields) = row, fields.count == 2, fields[0] == .string,
                  case .array(let operand) = fields[1], case .tuple(let lanes) = operand,
                  lanes == [.int, .int, .string, .bool] else {
                throw unsupported("invalid transition effect observation layout")
            }
            let signature = fieldRead("item", type: row, index: 0)
            let arguments = fieldRead("item", type: row, index: 1)
            let values = lanes.indices.map { fieldRead("argument", type: operand, index: $0) }
            declarations += try nativeDeclarations("""
            public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [SwiftTLA.TLAValue.StringLiteralType] {
                try Self._effectObservations(in: snapshot).map(\(effects).describe)
            }

            private static func _effectObservations(in snapshot: Snapshot) throws -> [SwiftTLA.TransitionEffectObservation] {
                try snapshot.\(variable(slot.id)).map { item in
                    SwiftTLA.TransitionEffectObservation(signature: \(signature), arguments: try \(arguments).map { argument in
                        try .init(tag: \(values[0]), integer: \(values[1]), string: \(values[2]), boolean: \(values[3]))
                    })
                }
            }
            """)
        }
        if model.supportsPublicActions {
            declarations.append("public typealias Expect = SwiftTLA.PublicActionExpectation<State, Action>")
        }
    }

    /// What an application runs the machine with (`SwiftTLA.LiveMachine`): `send(_:)` and `connect(_:isolation:)`
    /// come from the library, which takes the input as one step and then the turns of the process, one at a time, as
    /// the engine model `SystemScheduling` picks them. The machine says what its steps are and what leaves it: the
    /// requests of a step, as the model's `@Effects` enum.
    private func liveMachineDeclarations() throws -> [DeclSyntax] {
        let effects = model.effectsType
        let output = effects.map { $0 + ".Declaration" } ?? "Never"
        let decode = effects.map { "try \($0)._output(_request)" } ?? "throw SwiftTLA.TransitionEffectError.invalidRequest"
        let requests = effects == nil ? "[]" : "try Self._effectObservations(in: next._execution)"
        // One inside step for each turn of the process, in the order of its turns, as a system numbers a member's.
        let turns = processTurnActions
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
        return try nativeDeclarations("""
        public typealias Output = \(output)
        @_documentation(visibility: internal)
        public static func _liveOutput(_ _request: SwiftTLA.TransitionEffectObservation) throws -> Output {
            \(decode)
        }
        @_documentation(visibility: internal)
        public var _liveState: State { state }
        @_documentation(visibility: internal)
        public static var _liveInsideStepCount: SwiftTLA.TLAValue.IntegerLiteralType { \(turns.count) }
        @_documentation(visibility: internal)
        public func _liveInputOutcomes(_ action: Action) throws
            -> [(machine: Self, requests: [SwiftTLA.TransitionEffectObservation])] {
            var next = self
            try next.step(action)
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

    private func structuralEquivalence(_ type: CompiledValueType) throws -> String {
        let bodies = try structuralIdentityBodies(fields: [], cases: [], includingPublicState: false, value: type)
        return "{ (lhs: \(try swiftType(type)), rhs: \(try swiftType(type))) -> \(nativeBoolType) in\n\(bodies.equality)\n}"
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
        var programs = [program]
        var visitedPrograms: Set<CompilationIdentity> = []
        while let source = programs.popLast() {
            guard visitedPrograms.insert(source.identity).inserted else { continue }
            let api = try GeneratedMachineAPI(layout: source.layout, actions: source.behavior.actions)
            pending += api.variables.compactMap { source.variableTypes[$0.id] }
            pending += source.layout.parameters.compactMap { source.bindingTypes[$0.binder] }
            pending += source.checkingRegisterTypes.values
            stored += source.variableTypes.values
            for action in api.actions {
                pending += action.bindings.compactMap { $0.isPublic ? source.bindingTypes[$0.binder] : nil }
            }
            programs += source.refinements.map(\.abstract)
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
            publicTypes.contains(type) ? "public " : storedTypes.contains(type) ? "" : "private "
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
                "\(binding.argumentPrefix)\(try swiftType(program.bindingTypes[binding.binder]!))"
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

    func executionState(values: (VariableID) throws -> String) rethrows -> String {
        let publicState = try executionPublicState(values: values)
        let privateFields = try program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map {
            ", \(variable($0.id)): \(try values($0.id))"
        }.joined()
        return "Snapshot(state: \(publicState)\(privateFields))"
    }

    private func branchLocationDeclarations() throws -> [DeclSyntax] {
        guard !branchLocations.isEmpty else { return [] }
        let locations = branchLocations.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ",\n")
        return try nativeDeclarations(
            "public static var authoredBranchLocations: [\(nativeIntType): SwiftTLA.AuthoredBranchLocation] { [\(locations)] }")
    }

    private func updateDeclarations() throws -> [DeclSyntax] {
        let fields = try program.layout.variables.map {
            "var \(variable($0.id)): \(try swiftType(program.variableTypes[$0.id]!))? = nil"
        }.joined(separator: "\n")
        let carrySlots = zeroBasedStateFields.sorted { $0.ordinal < $1.ordinal }.map(variable)
        let carryFields = carrySlots.map { "var _carry_\($0) = false" }.joined(separator: "\n")
        let carryMerges = carrySlots.map { slot in
            "result._carry_\(slot) = (\(slot) == nil || _carry_\(slot)) && (other.\(slot) == nil || other._carry_\(slot))"
        }.joined(separator: "\n")
        let merges = try program.layout.variables.map { slot in
            let name = variable(slot.id)
            let type = program.variableTypes[slot.id]!
            if program.enums.hasAliasedCases(type) {
                return """
                guard SwiftTLA._nativeMergeUpdate(&result.\(name), other.\(name), equivalent: { lhs, rhs in
                    let _mergeEqual_\(name) = \(try structuralEquivalence(type))
                    return _mergeEqual_\(name)(lhs, rhs)
                }) else { return nil }
                """
            }
            return "guard SwiftTLA._nativeMergeUpdate(&result.\(name), other.\(name)) else { return nil }"
        }.joined(separator: "\n")
        let armMembers = branchLocations.isEmpty ? "" : """
            var arm: \(nativeIntType)?
            func entering(_ arm: \(nativeIntType)) -> Self {
                var result = self
                result.arm = self.arm == nil ? arm : -1
                return result
            }
        """
        let publicFields = model.api.variables.map { field in
            let previous = "state.state.\(field.swiftIdentifier)"
            let slot = variable(field.id)
            let value: String
            if zeroBasedStateFields.contains(field.id) || needsStateProjection(field.id) {
                let replacement = "(try \(slot).map { \(authoredStateValue(field.id, from: "$0")) }) ?? \(previous)"
                value = zeroBasedStateFields.contains(field.id)
                    ? "_carry_\(slot) ? \(previous) : \(replacement)"
                    : replacement
            } else {
                value = "\(slot) ?? \(previous)"
            }
            return "\(field.argumentLabel): \(value)"
        }.joined(separator: ", ")
        let hiddenSlots = program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map { variable($0.id) }
        let hiddenFields = hiddenSlots.map { ", \($0): \($0) ?? state.\($0)" }.joined()
        let updated = "Snapshot(state: State(\(publicFields))\(hiddenFields))"
        let declarations = try nativeDeclarations("""
        private struct _Updates: Sendable {
            \(armMembers)
            \(fields)
            \(carryFields)
            func merging(_ other: Self) -> Self? {
                var result = self
                \(merges)
                \(carryMerges)
                return result
            }
            func applying(to state: Snapshot)\(convertsAuthoredStorage ? " throws" : "") -> Snapshot {
                \(updated)
            }
        }
        """)
        return declarations
    }

    private func initialFailureBindingsSource(
        _ prefix: ArraySlice<(variable: VariableID, initialization: CompiledVariableInitialization)>,
        fragments: NativeExpressionFragments
    ) throws -> String {
        let captures = prefix.map { variable($0.variable) }
        let entries = try prefix.map { entry in
            let value = try formalValue(variable(entry.variable), type: program.variableTypes[entry.variable]!)
            let projected = fragments.insert(value)
            return "SwiftTLA._nativeFormalProjectionEntry(Self.__swifttlaFormalProjectionTokens, at: \(entry.variable.ordinal), value: \(projected))"
        }
        let capture = captures.isEmpty ? "" : "[" + captures.joined(separator: ", ") + "] in "
        return "{ \(capture)try SwiftTLA._nativeFormalProjection([\(entries.joined(separator: ", "))]) }"
    }

    /// The statements before one variable's scope, and the scope itself. A selection keeps the
    /// rest of the branch only if the selected state allows the value; a branch runs the rest once
    /// for each candidate, in a function whose parameters are the variables bound so far.
    private enum InitialScope {
        case selection(prefix: String, condition: String)
        case branch(prefix: String, variable: String, candidates: String, ordinal: Int, bound: [(name: String, type: String)])
    }

    private func selectedInitialRead(_ id: VariableID, field: String) throws -> String {
        if needsStateProjection(id) {
            let value = try nativeStateValue(id, from: "$0.\(field)")
            let effect = storesAuthoredString(id) ? "" : "try "
            return "\(effect)_selectedInitial.map { \(value) }"
        }
        return "_selectedInitial.map(\\.\(field))"
    }

    private mutating func initialStateSource(arguments: String, fragments: NativeExpressionFragments) throws -> (
        code: String, scopes: [InitialScope]
    ) {
        var code = ""
        var scopes: [InitialScope] = []
        for (index, initialization) in program.behavior.initializations.enumerated() {
            let type = program.variableTypes[initialization.variable]!
            let name = variable(initialization.variable)
            code += "evaluatingInitialBindings = \(try initialFailureBindingsSource(program.behavior.initializations.prefix(index), fragments: fragments))\n"
            switch initialization.initialization {
            case .value(let expression):
                code += "evaluatingInitializerOrdinal = \(initialization.variable.ordinal)\n"
                code += "let \(name): \(try swiftType(type)) = \(try self.expression(expression, state: ""))\n"
                code += "evaluatingInitializerOrdinal = nil\n"
                if let field = stateMemberNames[initialization.variable] {
                    let id = initialization.variable
                    let selectedValue = needsStateProjection(id) ? "_selectedValue\(id.ordinal)!" : "_selectedInitial!.\(field)"
                    if needsStateProjection(id) {
                        code += "let _selectedValue\(id.ordinal) = \(try selectedInitialRead(id, field: field))\n"
                    }
                    let condition: String
                    if type == .int {
                        condition = "SwiftTLA._nativeIntInitialMatches(_selectedInitial?.\(field), \(name))"
                    } else if containsSourceNominal(type) {
                        let order = "_initialValueOrder\(initialization.variable.ordinal)"
                        code += "let \(order) = \(try crossOrdering(type, type))\n"
                        condition = "_selectedInitial == nil || !(\(order)(\(selectedValue), \(name)) || \(order)(\(name), \(selectedValue)))"
                    } else {
                        condition = "_selectedInitial == nil || \(selectedValue) == \(name)"
                    }
                    scopes.append(.selection(prefix: code, condition: condition))
                    code = ""
                }
            case .memberOf(let expression):
                code += "evaluatingInitializerOrdinal = \(initialization.variable.ordinal)\n"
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
                } else if let members = try nominalSetElements(expression, state: "") {
                    candidateSource = "\(members).sorted(by: \(try crossOrdering(type, type)))"
                } else {
                    candidateSource = "\(try self.expression(expression, state: "")).sorted(by: \(try ordering(type)))"
                }
                let candidates: String
                if let field = stateMemberNames[initialization.variable] {
                    let selecting = try selectedInitialRead(initialization.variable, field: field)
                    let membershipDomain = randomSubsetOperands?.domain ?? expression
                    let membership = IRExpr(operation: .in, resultType: .bool, children: [
                        IRExpr(operation: .stateVariable(initialization.variable), resultType: type, children: []),
                        membershipDomain
                    ])
                    let eligible = randomSubsetOperands == nil
                        ? "\(name)_isMember"
                        : "\(name)_sampleLimit > 0 && \(name)_isMember"
                    let membershipSource = try self.expression(membership, state: "")
                    code += """
                    let \(name)Candidates: [\(try swiftType(type))] = try SwiftTLA._nativeInitialCandidates(
                        selecting: \(selecting),
                        enumerate: { \(candidateSource) },
                        contains: { \(name) in
                        let \(name)_isMember = \(membershipSource)
                        return \(eligible)
                        }
                    )
                    """
                    candidates = "\(name)Candidates"
                } else {
                    candidates = candidateSource
                }
                let bound = try program.behavior.initializations.prefix(index + 1).map {
                    (name: variable($0.variable), type: try swiftType(program.variableTypes[$0.variable]!))
                }
                scopes.append(.branch(
                    prefix: code, variable: name, candidates: candidates,
                    ordinal: initialization.variable.ordinal, bound: bound))
                code = ""
            }
        }
        if let selected = program.behavior.initialInvariant {
            let arguments = arguments.isEmpty ? "" : ", " + arguments
            code += "evaluatingInitialBindings = \(try initialFailureBindingsSource(program.behavior.initializations[...], fragments: fragments))\n"
            code += "let candidate = \(executionState(values: variable))\n"
            code += "if try Self._invariant\(selected.ordinal)(in: candidate, atLevel: 0\(arguments)) { SwiftTLA._appendNativeOutcome(&result, candidate) }\n"
        } else {
            code += "SwiftTLA._appendNativeOutcome(&result, \(executionState(values: variable)))\n"
        }
        return (code, scopes)
    }

    private func initialBranch(_ body: CodeBlockItemListSyntax) throws -> CodeBlockItemSyntax {
        let parsed = Parser.parse(source: """
        try SwiftTLA._visitNativeInitialBranch({}, onEvaluationFailure: { failure in
            SwiftTLA._appendNativeOutcome(&failures, SwiftTLA._nativeInitialFailure(
                evaluatingInitializerOrdinal,
                failure: failure, projectingBefore: evaluatingInitialBindings))
        })
        """)
        guard var item = parsed.statements.first,
              var attempt = item.item.as(TryExprSyntax.self),
              var call = attempt.expression.as(FunctionCallExprSyntax.self),
              var argument = call.arguments.first,
              var closure = argument.expression.as(ClosureExprSyntax.self) else {
            throw unsupported("initial branch declaration")
        }
        closure.statements = body
        argument.expression = ExprSyntax(closure)
        call.arguments[call.arguments.startIndex] = argument
        attempt.expression = ExprSyntax(call)
        item.item = .expr(ExprSyntax(attempt))
        return item
    }

    /// The initial-state code as straight-line statements. Nesting stays the same however many
    /// variables a model has: a selection is a `guard` that ends the branch, and the rest of a
    /// branch after a variable's candidates is a local function. The scopes are the last statement
    /// of the code before them, so `guard ... else { return }` ends the branch exactly where the
    /// enclosing `if` did. The functions are returned deepest first, so each calls one declared
    /// before it.
    private func initialBody(_ source: String, scopes: [InitialScope], fragments: NativeExpressionFragments) throws -> (
        functions: [CodeBlockItemSyntax], body: CodeBlockItemListSyntax
    ) {
        var body = Array(fragments.statements(source))
        var functions: [CodeBlockItemSyntax] = []
        for scope in scopes.reversed() {
            switch scope {
            case .selection(let prefix, let condition):
                let selection = StmtSyntax("guard \(raw: condition) else { return }")
                // The rest of the branch starts on its own line: a statement straight after the guard's brace does not parse.
                if let first = body.first, !first.leadingTrivia.contains(where: \.isNewline) {
                    body[0] = first.with(\.leadingTrivia, .newlines(1) + first.leadingTrivia)
                }
                body = Array(fragments.statements(prefix))
                    + [CodeBlockItemSyntax(item: .stmt(selection)).with(\.leadingTrivia, .newlines(1))]
                    + body
            case .branch(let prefix, let variable, let candidates, let ordinal, let bound):
                let name = "_initialBranch\(ordinal)"
                let parameters = bound.map { "_ \($0.name): \($0.type)" }.joined(separator: ", ")
                let function = try FunctionDeclSyntax("func \(raw: name)(\(raw: parameters)) throws") {
                    CodeBlockItemListSyntax(body)
                }
                functions.append(CodeBlockItemSyntax(item: .decl(DeclSyntax(function))).with(\.leadingTrivia, .newlines(1)))
                let call = Parser.parse(source: "try \(name)(\(bound.map(\.name).joined(separator: ", ")))").statements
                let branch = try initialBranch(call).with(\.leadingTrivia, .newlines(1))
                let loop = try ForStmtSyntax("for \(raw: variable) in \(raw: fragments.insert(candidates))") {
                    ExprSyntax("evaluatingInitializerOrdinal = nil")
                    branch
                }
                let statement = CodeBlockItemSyntax(item: .stmt(StmtSyntax(loop.with(\.sequence, fragments.assemble(loop.sequence)))))
                body = Array(fragments.statements(prefix)) + [statement.with(\.leadingTrivia, .newlines(1))]
            }
        }
        return (functions, CodeBlockItemListSyntax(body))
    }

    mutating func initialDeclarations(parameters: String, arguments: String) throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let source = try initialStateSource(arguments: arguments, fragments: fragments)
        let hasRandomSubset = hasRandomSubsetInitializer
        let appendedParameters = parameters.isEmpty ? "" : ", " + parameters
        let appendedArguments = arguments.isEmpty ? "" : ", " + arguments
        let samplingParameter = hasRandomSubset ? ", _sampleRandomSubset: \(nativeBoolType) = false" : ""
        let unselectedArguments = "_selectedInitial: nil as State?\(hasRandomSubset ? ", _sampleRandomSubset: false" : "")\(appendedArguments)"
        let body = try initialBody(source.code, scopes: source.scopes, fragments: fragments)
        let prefix = Parser.parse(source: """
        var result: [Snapshot] = []
        var failures: [SwiftTLA.InitialEvaluationFailure] = []
        var evaluatingInitializerOrdinal: \(nativeIntType)?
        var evaluatingInitialBindings: @Sendable () throws -> SwiftTLA.TLAStateProjection = { try SwiftTLA._nativeFormalProjection([]) }
        """).statements
        let branch = try initialBranch(body.body).with(\.leadingTrivia, .newlines(1))
        let returning = Parser.parse(source: "return SwiftTLA._nativeInitialOutcomes(states: result, failures: failures)")
            .statements.map { $0.with(\.leadingTrivia, .newlines(1)) }
        let statements = CodeBlockItemListSyntax(Array(prefix) + body.functions + [branch] + returning)
        let initial = try FunctionDeclSyntax("private static func _initialStates(_selectedInitial: State? = nil\(raw: samplingParameter)\(raw: appendedParameters)) throws -> SwiftTLA.InitialEvaluationOutcomes<Snapshot>") {
            statements
        }
        let makeDefault: String
        let preferredFields = try model.api.variables.compactMap { field -> String? in
            guard let value = program.layout.variables[field.id.ordinal].preferredValue else { return nil }
            guard let type = program.variableTypes[field.id] else {
                throw unsupported("preferred initial state field " + field.argumentLabel)
            }
            let valueSource = try literal(value, as: type)
            let needsType = needsStateProjection(field.id) || zeroBasedStateFields.contains(field.id)
            let native = needsType ? "(\(valueSource) as \(try swiftType(type)))" : valueSource
            return field.argumentLabel + ": " + authoredStateValue(field.id, from: native)
        }
        if !preferredFields.isEmpty || program.layout.hasEmptyPreferredStart {
            makeDefault = "return try Self.makeMachine(State(" + preferredFields.joined(separator: ", ") + ")" + appendedArguments + ")"
        } else {
            makeDefault = """
            let execution = try SwiftTLA._singleNativeOutcome(
                Self._completedInitialStates(\(unselectedArguments)) as [Snapshot], missing: .noInitialState, ambiguous: .ambiguousInitialState)
            return Self(execution: execution\(appendedArguments))
            """
        }
        var declarations = [DeclSyntax(initial)]
        declarations += try nativeDeclarations("""
        private static func _completedInitialStates(_selectedInitial: State? = nil\(samplingParameter)\(appendedParameters)) throws -> [Snapshot] {
            let outcome: SwiftTLA.InitialEvaluationOutcomes<Snapshot> = try Self._initialStates(_selectedInitial: _selectedInitial\(hasRandomSubset ? ", _sampleRandomSubset: _sampleRandomSubset" : "")\(appendedArguments))
            return try SwiftTLA._completeNativeInitialOutcomes(outcome)
        }
        public static func initialOutcomes(\(parameters)) throws -> SwiftTLA.InitialEvaluationOutcomes<Self> {
            let outcome: SwiftTLA.InitialEvaluationOutcomes<Snapshot> = try Self._initialStates(\(unselectedArguments))
            return SwiftTLA._mapNativeInitialOutcomes(outcome) { Self(execution: $0\(appendedArguments)) }
        }
        public static func initialMachines(\(parameters)) throws -> [Self] {
            SwiftTLA._mapNativeOutcomes(try Self._completedInitialStates(\(unselectedArguments)) as [Snapshot]) { Self(execution: $0\(appendedArguments)) }
        }
        public static func makeMachine(\(parameters)) throws -> Self {
            \(makeDefault)
        }
        public static func makeMachine(_ initial: State\(appendedParameters)) throws -> Self {
            let execution = try SwiftTLA._singleNativeOutcome(
                Self._completedInitialStates(_selectedInitial: initial as State?\(hasRandomSubset ? ", _sampleRandomSubset: false" : "")\(appendedArguments)) as [Snapshot], missing: .invalidInitialState, ambiguous: .ambiguousInitialState)
            return Self(execution: execution\(appendedArguments))
        }
        """)
        if hasRandomSubset {
            declarations += try nativeDeclarations("""
            public static func sampledInitialMachines(\(parameters)) throws -> [Self] {
                SwiftTLA._mapNativeOutcomes(try Self._completedInitialStates(_selectedInitial: nil as State?, _sampleRandomSubset: true\(appendedArguments)) as [Snapshot]) { Self(execution: $0\(appendedArguments)) }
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
            guard let _json\(index) = formalJSON.value(for: SwiftTLA._nativeFormalProjectionToken(Self.__swifttlaFormalProjectionTokens, at: \(index))) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: \(String(reflecting: variable.formalName)))
            }
            let _decoded\(variable.id.ordinal): \(try swiftType(type)) = \(try formalJSONValue("_json\(index)", type: type))
            """
        }.joined(separator: "\n")
        let fields = model.api.variables.map {
            "\($0.swiftIdentifier): \(authoredStateValue($0.id, from: "_decoded\($0.id.ordinal)"))"
        }.joined(separator: ", ")
        let appendedArguments = arguments.isEmpty ? "" : ", \(arguments)"
        return try nativeDeclarations("""
        @_documentation(visibility: internal)
        public func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self? {
            guard formalJSON.count == \(program.layout.variables.count) else { return nil }
            do {
                \(decoded)
                return try Self.makeMachine(State(\(fields))\(appendedArguments))
            } catch is TLAStateProjectionDiagnostic {
                return nil
            } catch GeneratedMachineError.invalidInitialState {
                return nil
            }
        }
        """)
    }

    mutating func actionFunctions(_ action: CompiledAction, guards: NativeCheckingGuards? = nil,
        fragments: NativeExpressionFragments? = nil) throws -> (
        source: String, branchEntries: Set<String>
    ) {
        func operand(_ value: IRExpr) throws -> (reference: String, source: String, canThrow: Bool) {
            let parsed = try compactOperand(value)
            return (fragments?.insert(parsed.syntax) ?? parsed.source, parsed.source, parsed.tokens.contains("try"))
        }
        var pending: [(node: IRAction, id: Int, bindings: [BinderID])] = [(action.body, 0, [])]
        var branchEntries: Set<String> = ["_actionPart0"]
        var nextID = 1
        var declarations: [String] = []
        while let (node, id, bindings) = pending.popLast() {
            func childCall(_ child: IRAction, binding: BinderID? = nil,
                           updates: String = "updates", emit: String = "emit") -> String {
                let childBindings: [BinderID]
                switch (node, child) {
                case (.and, .assign(_, let value)) where value.children.isEmpty:
                    if case .boundValue(let read) = value.operation {
                        childBindings = bindings.filter { $0 == read }
                    } else {
                        childBindings = bindings
                    }
                case (.and, .unchanged):
                    childBindings = []
                case (.and, .guard_(let predicate)) where predicate.booleanConstant != nil:
                    childBindings = []
                default:
                    childBindings = bindings + (binding.map { [$0] } ?? [])
                }
                let childID = nextID
                if case .ifElse = node { branchEntries.insert("_actionPart\(childID)") }
                nextID += 1
                pending.append((child, childID, childBindings))
                let arguments = childBindings.map(binder) + [updates, emit]
                return "try _actionPart\(childID)(\(arguments.joined(separator: ", ")))"
            }
            // One alternative of a disjunction or existential. Its updates are kept until it finishes,
            // so an execution limit inside it stops the traversal before any of them is delivered.
            // A model failure ends only this alternative: the first one is thrown after the last
            // alternative. A consumer's error comes from `emit`, outside the `do`, and is not caught.
            func alternative(_ visit: String) -> String {
                """
                do {
                    \(visit)
                } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
                    if _firstFailure == nil { _firstFailure = failure }
                }
                for _update in _branchUpdates { try emit(_update) }
                """
            }
            let body: String
            var forwardsChildren = false
            switch node {
            case .assign(let variableID, let value):
                let slot = variable(variableID)
                let evaluated = try operand(value)
                body = "if let merged = updates.merging(_Updates(\(slot): \(evaluated.reference))) { try emit(merged) }"
            case .unchanged(let variableID):
                let slot = variable(variableID)
                let value = try stateValue(variableID)
                let carry = zeroBasedStateFields.contains(variableID) ? ", _carry_\(slot): true" : ""
                body = "if let merged = updates.merging(_Updates(\(slot): \(value)\(carry))) { try emit(merged) }"
            case .guard_(let predicate):
                let passed = predicate.authoredArmOffset.map { "updates.entering(\($0))" } ?? "updates"
                let rejection = guardRejection(predicate)
                if let constant = predicate.booleanConstant {
                    body = constant ? "try emit(\(passed))" : rejection
                } else {
                    let source = try operand(predicate)
                    try guards?.record(predicate, source: source.source, emitter: self)
                    body = "guard \(source.reference) else { \(rejection) }\ntry emit(\(passed))"
                }
            case .existsAction(let binding, let domainExpression, let child):
                let domain = try operand(domainExpression).reference
                guard let element = program.bindingTypes[binding] else { throw unsupported("missing choice element type") }
                let choices: String
                if case .set = domainExpression.resultType, let order = try? ordering(element) {
                    choices = "SwiftTLA._nativeSorted(\(domain), by: \(order))"
                } else {
                    // Preserve ordered sequences and opaque domains without a native comparator.
                    choices = domain
                }
                let visit = childCall(child, binding: binding, emit: "{ SwiftTLA._appendNativeOutcome(&_branchUpdates, $0) }")
                body = """
                var _firstFailure: NativeMachineEvaluationError?
                var _branchUpdates: [_Updates] = []
                for \(binder(binding)) in \(choices) {
                    SwiftTLA._nativeClearBuffer(&_branchUpdates)
                    \(alternative(visit))
                }
                if let _firstFailure { throw _firstFailure }
                """
            case .define(let definition, let value, let child):
                let rhs = try operand(value)
                let capture = try actionBindingSource(definition, action: action.id, source: rhs.reference,
                    type: value.resultType, canThrow: rhs.canThrow, scopesWrite: true,
                    onFailure: "SwiftTLA._appendNativeOutcome(&failures, failure)\nreturn")
                forwardsChildren = definition.target != nil
                body = capture + "\n" + childCall(child, binding: definition.binder)
            case .ifElse(let condition, let yes, let no):
                let value = try operand(condition)
                let ifFalse = childCall(no)
                let ifTrue = childCall(yes)
                body = "if (\(value.reference)) { \(ifTrue) } else { \(ifFalse) }"
            case .and(let lhs, let rhs):
                if let group = capturedWriteGroup(node, in: program) {
                    let fields = group.map { "group.\(variable($0.target)) = \(binder($0.binding))" }
                    body = (["var group = _Updates()"] + fields + [
                        "if let merged = updates.merging(group) { try emit(merged) }"
                    ]).joined(separator: "\n")
                } else {
                    forwardsChildren = true
                    let right = childCall(rhs, updates: "candidate")
                    body = childCall(lhs, emit: "{ candidate in \(right) }")
                }
            case .or(let lhs, let rhs):
                let second = childCall(rhs, emit: "{ SwiftTLA._appendNativeOutcome(&_branchUpdates, $0) }")
                let first = childCall(lhs, emit: "{ SwiftTLA._appendNativeOutcome(&_branchUpdates, $0) }")
                body = """
                var _firstFailure: NativeMachineEvaluationError?
                var _branchUpdates: [_Updates] = []
                \(alternative(first))
                SwiftTLA._nativeClearBuffer(&_branchUpdates)
                \(alternative(second))
                if let _firstFailure { throw _firstFailure }
                """
            }
            let parameters = (try bindings.map {
                "_ \(binder($0)): \(try swiftType(program.bindingTypes[$0]!))"
            } + ["_ updates: _Updates", "_ emit: (_Updates) throws -> Void"]).joined(separator: ", ")
            let checkedBody: String
            if forwardsChildren {
                // Children collect their own model failures; the outer emit shields consumer errors.
                checkedBody = body
            } else if case .guard_(let predicate) = node, predicate.booleanConstant == false {
                checkedBody = body
            } else {
                checkedBody = """
                do {
                    \(body)
                } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
                    SwiftTLA._appendNativeOutcome(&failures, failure)
                }
                """
            }
            declarations.append("""
            func _actionPart\(id)(\(parameters)) throws {
                \(checkedBody)
            }
            """)
        }
        let failureBinding: String
        if case .guard_(let predicate) = action.body, predicate.booleanConstant == false {
            failureBinding = "let"
        } else {
            failureBinding = "var"
        }
        let interruption = action.body.emitsAtMostOneCandidate ? "cause"
            : "SwiftTLA._preserveNativeEvaluationFailures(cause, failures)"
        return ("""
            \(failureBinding) failures: [NativeMachineEvaluationError] = []
            func emit(_ update: _Updates) throws {
                do { try _emit(update) }
                catch { throw _StopSuccessorTraversal(cause: error) }
            }
            \(declarations.joined(separator: "\n"))
            do { try _actionPart0(_Updates(), emit) }
            catch let stop as _StopSuccessorTraversal {
                if let cause = stop.cause { throw \(interruption) }
                throw stop
            }
            return failures
            """,
            branchEntries)
    }

    fileprivate func updateSignature(_ action: CompiledAction, configurationParameters: String) throws -> String {
        let parameters = try action.bindings.map {
            "\(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))"
        }.joined(separator: ", ")
        return """
        private static func _visitUpdates\(action.id.ordinal)(from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters), checking context: inout CheckingContext<CheckingRegisters>?,
                                                   _ _emit: (_Updates) throws -> Void) throws -> [NativeMachineEvaluationError]
        """
    }

    /// The declarations of an action's step, and its one body when the step has one outcome at most.
    mutating func actionImplementation(_ action: CompiledAction, configurationParameters: String) throws
        -> (declarations: [DeclSyntax], body: StepBody?) {
        let previous = checkingContextName
        checkingContextName = "context"
        defer { checkingContextName = previous }
        let name = model.api.actions.first { $0.compiledAction == action.id }?.swiftIdentifier
            ?? action.declaration.name
        let line: [CompactStep]?
        switch stepImplementation(of: action) {
        case .fieldIdentity(let plan):
            return try fieldIdentityStep(action, plan: plan, name: name.filter { $0 != "`" })
        case .body(let steps):
            let body = try stepBody(action, steps: steps, name: name.filter { $0 != "`" })
            return ([body.declaration], body)
        case .updates(let steps): line = steps
        }
        let signature = try updateSignature(action, configurationParameters: configurationParameters)
        let guards = action.guardOutlining.flatMap { $0.calls.isEmpty ? nil : NativeCheckingGuards($0) }
        if let steps = line {
            let declaration = try compactTransition(steps, action: action.id, signature: signature, name: name, guards: guards)
            return ([guards?.outlining(declaration) ?? declaration], nil)
        }
        let fragments = NativeExpressionFragments()
        // Every action part reads the visitor's one snapshot `state`.
        let (projections, parts) = try projectingStateOnce { emitter in
            try emitter.actionFunctions(action, guards: guards, fragments: fragments)
        }
        let source = "\(signature) {\n    \((projections + [parts.source]).joined(separator: "\n"))\n}"
        // SwiftParser defaults to 20 levels in Debug and 256 in Release. Generated visitors use the Release limit in both.
        var parser = Parser(source, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        guard !file.hasError, file.statements.count == 1,
              let skeleton = file.statements.first?.item.as(FunctionDeclSyntax.self) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.action.visitor.\(action.id.ordinal)", expected: "one valid Swift declaration",
                actual: file.hasMaximumNestingLevelOverflow ? "parser nesting limit exceeded" : "invalid generated Swift",
                nextSafeAction: "Report this native code generation failure.")
        }
        let parsed = fragments.assemble(skeleton)
        guard !parsed.hasError else { throw unsupported("invalid generated action operand") }
        let declaration = DeclSyntax(sharingActionLeaves(parsed, branchEntries: parts.branchEntries))
        return ([guards?.outlining(declaration) ?? declaration], nil)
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
        /// Whether `value` is a member, by the collection's own `contains`.
        let membership: (_ value: String) -> String
        /// Whether either expression reads the author's struct.
        let readsModel: Bool
    }

    /// The values of `binding` of `action`, read from the author's struct `loaded`: the methods the macro declares for
    /// the parameter's `@In(values)` (`StructModelSyntax.domainFunctions`), which evaluate the author's own expression, or
    /// the values of the parameter's type for a Bool or finite enum parameter written without one. Nil when the machine
    /// does not load the author's struct.
    func authoredDomain(_ binding: CompiledActionBinding, of action: CompiledAction, loaded: String) throws -> AuthoredDomain? {
        guard model.loadsAuthoredState, let authored = model.surface.authoredStruct else { return nil }
        guard let name = authoredMethod(of: action.id)?.name,
              let index = action.bindings.firstIndex(where: { $0.binder == binding.binder }) else {
            throw unsupported("a parameter of '\(action.renderedName)' whose values the machine cannot read from the author's struct")
        }
        let function: String?
        if let process = authored.process, process.turns.contains(where: { $0.name == name }) {
            // A turn's one binding is the identifier of its process, whose values the process function's `@In` gives.
            guard process.hasParameter, index == 0 else {
                throw unsupported("a parameter of turn '\(name)' that is not the process identifier")
            }
            function = process.memberDomain
        } else {
            guard let method = authored.actions[name], method.domains.count == action.bindings.count else {
                throw unsupported("a parameter of '\(name)' without its domain")
            }
            function = method.domains[index]
        }
        if let function {
            return AuthoredDomain(values: "\(loaded).\(function)()",
                membership: { "\(loaded).\(function)(contains: \($0))" }, readsModel: true)
        }
        // A Bool or a finite enum ranges over every value of its type, which the compiler knows.
        let members: [CompiledValue]
        if let literal = binding.literalMembers {
            members = literal
        } else if case .value(.set(let values)) = binding.domain.operation {
            members = Array(values)
        } else {
            throw unsupported("a parameter of '\(name)' with neither `@In` nor a finite type")
        }
        let element = program.bindingTypes[binding.binder]!
        let values = "SwiftTLA._authoredDomain([\(try members.map { try literal($0, as: element) }.joined(separator: ", "))]"
            + " as [\(try swiftType(element))])"
        return AuthoredDomain(values: values, membership: { "\(values).contains(\($0))" }, readsModel: false)
    }

    mutating func enabledDeclarations(configurationParameters: String, configurationArguments: String, bodies: [ActionID: StepBody]) throws -> [DeclSyntax] {
        guard !enabledActionIDs.isEmpty else { return [] }
        var declarations: [DeclSyntax] = []
        for index in program.behavior.enabledActionIndices {
            let action = program.behavior.actions[index]
            guard enabledActionIDs.contains(action.id) else { continue }
            let unary = action.bindings.count == 1
            let selectionParameter = try unary ? ", for selected: \(swiftType(program.bindingTypes[action.bindings[0].binder]!))? = nil" : ""
            let selectionArgument = unary ? ", for: selected" : ""
            var loops = ""
            var closing = ""
            var arguments: [String] = []
            var selectedMembership: (name: String, source: String)?
            let projections: [String]
            let domains: [String]
            let authored = try action.bindings.compactMap { try authoredDomain($0, of: action, loaded: "_model") }
            let projectsModel = authored.contains(where: \.readsModel)
            if !authored.isEmpty {
                // The author's struct holds the state; each `@In` domain is the author's expression evaluated on it.
                projections = projectsModel
                    ? ["let _model = try Self._authoredModel(state\(configurationArguments))"] : []
                domains = authored.map(\.values)
                if unary {
                    let name = binder(action.bindings[0].binder)
                    selectedMembership = (name, authored[0].membership(name))
                }
            } else {
                // The domains and the selected argument's membership read the one snapshot `state`.
                (projections, domains) = try projectingStateOnce { emitter in
                    try action.bindings.map { binding in
                        let name = emitter.binder(binding.binder)
                        if unary, let plan = emitter.argumentMembership(of: binding) {
                            selectedMembership = (name, try emitter.membershipSource(plan, candidate: name,
                                type: emitter.program.bindingTypes[binding.binder]!, state: "state."))
                        }
                        return try emitter.actionDomain(binding, state: "state.")
                    }
                }
            }
            for (binding, domain) in zip(action.bindings, domains) {
                let name = binder(binding.binder)
                loops += "for \(name) in \(domain) {\n"
                // A selected argument of an authored domain is tested by membership before the loops.
                if unary, authored.isEmpty {
                    let type = program.bindingTypes[binding.binder]!
                    // A checked scalar argument keeps its own equality even if another collection registers this type.
                    let identity = fieldIdentityArgument(action.id) == nil ? typeDeclarations.identityElements.firstIndex(of: type) : nil
                    let mismatch = identity.map {
                        "!_SetIdentity\($0).equal(selected, \(name))"
                    } ?? "!SwiftTLA._nativeEqual(selected, \(name))"
                    loops += "if let selected, \(mismatch) { continue }\n"
                }
                closing += "}\n"
                arguments.append("\(name): \(name)")
            }
            let visitor = authoredMethod(of: action.id) == nil ? "_visitUpdates\(action.id.ordinal)" : "_visitSuccessors\(action.id.ordinal)"
            let extra = arguments.isEmpty ? "" : ", " + arguments.joined(separator: ", ")
            // The author's step takes the struct loaded once for the state, here the one the domains read when they read it.
            var loaded = ""
            var load: [String] = []
            if bodies[action.id] == nil, authoredMethod(of: action.id) != nil {
                loaded = ", model: _loaded"
                load = [projectsModel ? "let _loaded: \(loadedModelType) = .success(_model)" : loadedModel(of: "state", configurationArguments)]
            }
            let step = try bodies[action.id].map { body in
                if body.usesTypedState {
                    let argument = fieldIdentityArgument(action.id)
                    let captured = argument.map { ", \($0.capturedArgument)" } ?? ""
                    let capture = argument.map { $0.capture + "\n    " } ?? ""
                    let checking = body.usesContext ? ", checking: &context" : ""
                    return """
                    \(capture)var _typedState = state.state
                    if try Self.\(stepBodyName(action.id))(&_typedState\(captured)\(checking)) { return true }
                    """
                }
                // The step body runs on copies of the variables it writes.
                let copies = try body.variables.filter(\.writes).map { "var \(variable($0.id)) = \(try stateValue($0.id))" }
                let arm = body.tracksArm ? ["var _arm: \(nativeIntType)? = nil"] : []
                let call = try stepBodyCall(body, action: action, value: { id, writes in
                    try writes ? variable(id) : stateValue(id)
                }, context: "context", arm: "_arm")
                return (copies + arm + ["if \(call) { return true }"]).joined(separator: "\n")
            } ?? """
                var enabled = false
                let failures = try \(visitor)(from: state\(extra)\(configurationArguments)\(loaded), checking: &context) { _ in enabled = true }
                if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
                if enabled { return true }
                """
            // One selected argument is tested against the domain; only a search for any argument walks it.
            var selectedStep = ""
            if let selectedMembership {
                selectedStep = """
                if let \(selectedMembership.name) = selected {
                    guard \(selectedMembership.source) else { return false }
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
                var context: CheckingContext<CheckingRegisters>?
                return try _isEnabled\(action.id.ordinal)(in: state\(selectionArgument)\(configurationArguments), checking: &context)
            }
            private static func _isEnabled\(action.id.ordinal)(in state: Snapshot\(selectionParameter)\(configurationParameters), checking context: inout CheckingContext<CheckingRegisters>?) throws -> \(nativeBoolType) {
                try SwiftTLA._nativeWithoutWriteHistory(&context) { context in
                    \(evaluation)
                }
            }
            """)
        }
        return declarations
    }

    var stepsThroughAuthoredMethods: Bool { model.stepsThroughAuthoredMethods }

    /// The author's struct holding one state of one configuration: its stored properties and, in a process model, where
    /// the process stands. A step and a claim both start from it, so `position` reads the same in both. It is built with
    /// the loading initializer the model's extension declares, which runs nothing of the author's `init`.
    mutating func authoredModelFunction(configurationParameters: String) throws -> String? {
        guard model.loadsAuthoredState, let authored = model.surface.authoredStruct else { return nil }
        // State and Configuration hold the author's own types, so each moves as it is.
        var arguments = ["_swiftTLALoading: state.state"]
        if !authored.inputs.isEmpty { arguments.append("configuration: configuration") }
        guard program.layout.variables.allSatisfy({ stateMemberNames[$0.id] != nil || $0.declaration.origin != .source }) else {
            throw unsupported("a stored field outside State")
        }
        // `position` in the author's struct reads where the process stands in this state.
        if let counter = program.layout.variables.first(where: { $0.declaration.origin == .programCounter }),
           let process = authored.process {
            let slot = "state." + variable(counter.id)
            // A family whose members the machine stores in another type than the author's finds each member's entry the way
            // a step does: with the key its position guard reads.
            var key = ""
            if process.hasParameter, let turn = process.turns.first,
               let action = emittedActions.first(where: { authoredMethod(of: $0.id)?.0 == turn.name }) {
                if let member = action.bindings.first.map({ binder($0.binder) }),
                   let read = try processKey(of: action, counter: counter.id), read != member {
                    key = ", key: { \(member) in \(read) }"
                }
            }
            arguments.append("position: " + (process.hasParameter
                ? "SwiftTLA._authoredPositions(\(slot), Self._authoredPosition\(key))" : "Self._authoredPosition(\(slot))"))
        }
        let load = authoredLoad(model.surface.typeName, arguments: arguments, defaultsChoose: authored.defaultsChoose)
        return """
        private static func _authoredModel(_ state: Snapshot\(configurationParameters)) throws -> \(model.surface.typeName) {
            return \(load)
        }
        """
    }

    /// The author's struct loaded once for a state, or the error loading it threw. A step or claim that reads the struct
    /// takes it from here, and throws the error where it would have loaded the struct itself.
    var loadedModelType: String { "Swift.Result<\(model.surface.typeName), any Swift.Error>" }

    /// Declares `_loaded`: `state` loaded once into the author's struct, or the error loading it threw.
    func loadedModel(of state: String, _ configurationArguments: String) -> String {
        "let _loaded: \(loadedModelType) = Swift.Result(catching: { try Self._authoredModel(\(state)\(configurationArguments)) })"
    }

    /// The author's struct `type` built with its loading initializer from `arguments`. Swift runs a stored property's
    /// written start in every initializer, the loading one too, and the initializer then replaces the value. A start
    /// that calls `#anyOf` runs with a choice to take.
    func authoredLoad(_ type: String, arguments: [String], defaultsChoose: Bool) -> String {
        // A label in an argument list is never escaped, whatever word it is.
        let plain = arguments.map { argument -> String in
            guard argument.hasPrefix("`"), let end = argument.dropFirst().firstIndex(of: "`"),
                  argument[argument.index(after: end)...].hasPrefix(":") else { return argument }
            return String(argument[argument.index(after: argument.startIndex)..<end]) + argument[argument.index(after: end)...]
        }
        let build = "\(type)(\(plain.joined(separator: ", ")))"
        guard defaultsChoose else { return build }
        return "\(build.contains("try ") ? "try " : "")SwiftTLA._buildAuthoredModel { \(build) }"
    }

    /// A claim that reads the author's own property: the value of the property on `_model`, the author's struct that the
    /// caller loaded from the state. Nil when the claim keeps its generated evaluation: a model that does not step through
    /// its methods, or a claim the reader did not record (a reachability goal of a model that reads
    /// `Checking.level`). `level` names the level the state was found at, where the claim has one.
    func authoredClaimValue(property: String?, enabledActions: Set<ActionID>, configurationArguments: String,
                            level: String? = nil) -> String? {
        authoredClaimRead(properties: property.map { [$0] } ?? [], level: level).map {
            authoredModelValue($0, enabledActions: enabledActions, configurationArguments: configurationArguments)
        }
    }

    /// A predicate the author writes as several properties, `@Constraint` or `@Assumption`: the conjunction of the
    /// properties in source order, as the compiled predicate conjoins its clauses. Nil when the clauses of the compiled
    /// predicate are not the recorded properties one for one.
    func authoredClaimBody(properties: [String], of query: CompiledStateQuery, configurationArguments: String) -> String? {
        guard properties.count == query.clauseSourceOffsets.count else { return nil }
        return authoredClaimRead(properties: properties, level: nil).map {
            authoredModelRead($0, enabledActions: query.enabledActions, configurationArguments: configurationArguments)
        }
    }

    /// The conjunction of the author's `properties` on `_model`.
    private func authoredClaimRead(properties: [String], level: String?) -> String? {
        guard model.loadsAuthoredState, !properties.isEmpty else { return nil }
        var read = properties.map { "_model.`\($0)`" }.joined(separator: " && ")
        // `Checking.level` in the property reads the level the state was found at.
        if let level, model.surface.authoredStruct?.readsCheckingLevel == true {
            read = "SwiftTLA._withCheckingLevel(\(level)) { \(read) }"
        }
        return read
    }

    /// Loads `state` into the author's struct as `_model` and returns `read`.
    func authoredModelRead(_ read: String, enabledActions: Set<ActionID>, configurationArguments: String) -> String {
        """
        let _model = try Self._authoredModel(state\(configurationArguments))
        return \(authoredModelValue(read, enabledActions: enabledActions, configurationArguments: configurationArguments))
        """
    }

    /// `read` on `_model`. A claim that asks `isEnabled(.action(...))` or `isEnabled(.next)` gets the machine's answer for
    /// the same state.
    private func authoredModelValue(_ read: String, enabledActions: Set<ActionID>, configurationArguments: String) -> String {
        let machine = "Self(execution: state\(configurationArguments))"
        return enabledActions.isEmpty ? read : "try SwiftTLA._withAuthoredEnabledness({ (_action: Action) in "
            + "try \(machine).isEnabled(_action) }, next: { try !\(machine).enabledActions().isEmpty }) { \(read) }"
    }

    /// The author's `@ActionConstraint` methods, called on the state before the step with the state after it, conjoined in
    /// source order as the compiled predicate conjoins its clauses. Nil when the model keeps the generated evaluation, or
    /// when the clauses of the compiled predicate are not the recorded methods one for one.
    func authoredActionConstraintBody(methods: [String], of query: CompiledStateQuery, configurationArguments: String) -> String? {
        guard model.loadsAuthoredState, !methods.isEmpty, methods.count == query.clauseSourceOffsets.count else { return nil }
        return """
        let _model = try Self._authoredModel(state\(configurationArguments))
        let _next = try Self._authoredModel(nextState\(configurationArguments))
        return \(methods.map { "_model.`\($0)`(next: _next)" }.joined(separator: " && "))
        """
    }

    /// The table of the author's process function and the location of each turn it can stand at.
    func authoredProcessDeclarations() throws -> String? {
        guard stepsThroughAuthoredMethods, let process = model.surface.authoredStruct?.process else { return nil }
        let cases = try process.turns.enumerated().map { index, turn in
            "case \(index): return _ControlLocation.location\(try location(ofAction: turn.action).ordinal)"
        }.joined(separator: "\n")
        let done = program.layout.controlLocations.first { $0.sourceName == CompilerControlSymbol.done.rawValue }
        let finished = done.map { "return _ControlLocation.location\($0.id.ordinal)" }
            ?? #"Swift.preconditionFailure("The process function returned, but the model has no finished position.")"#
        // What each turn returns, so the table can find a turn that a state stands at before any step led there.
        let results = process.turns.map { turn in
            switch turn.result {
            case .unit, .progressUnit: ".nothing"
            case .boolean, .progressBoolean: ".boolean"
            case .optionalBoolean: ".optionalBoolean"
            case .value, .progressValue: ".handed"
            case .optionalValue: ".optionalHanded"
            }
        }.joined(separator: ", ")
        // The author's `Position` for each location the process can stand at: the location of a step, or `.finished`.
        var positions = try process.turns.map { turn in
            (try location(ofAction: turn.action), ".`\(turn.name)`")
        }
        if let done { positions.append((done.id, ".finished")) }
        var arms = positions.map { "case .location\($0.0.ordinal): return \($0.1)" }
        if Set(positions.map(\.0)).count < program.layout.controlLocations.count {
            arms.append(#"default: Swift.preconditionFailure("The process stands at a location that is no step of its function.")"#)
        }
        // Swift allows no static stored property in a generic type, so a generic model builds its control on each use.
        let control = "SwiftTLA._AuthoredProcessControl(turns: [\(results)])"
        let controlDeclaration = model.surface.authoredStruct?.isGeneric == true
            ? "private static var _processControl: SwiftTLA._AuthoredProcessControl { \(control) }"
            : "private static let _processControl = \(control)"
        return """
        \(controlDeclaration)
        private static func _turnLocation(_ turn: SwiftTLA.TLAValue.IntegerLiteralType) throws -> _ControlLocation {
            switch turn {
            \(cases)
            default: \(finished)
            }
        }
        private static func _authoredPosition(_ location: _ControlLocation) -> \(model.surface.typeName).Position {
            switch location {
            \(arms.joined(separator: "\n"))
            }
        }
        """
    }

    /// The control location at which the process stands before the turn whose action is named `formal` runs. A step inside a
    /// procedure has the location the procedure's name qualifies, as its action has.
    private func location(ofAction formal: String) throws -> ControlLocationID {
        let matches = program.layout.controlLocations.filter { $0.renderedName == formal }
        guard matches.count == 1, let location = matches.first else {
            throw unsupported("process turn '\(formal)' has no single control location")
        }
        return location.id
    }

    /// The author's method that `action` runs, when the machine steps through it.
    func authoredMethod(of action: ActionID) -> (name: String, labels: [String?])? {
        guard stepsThroughAuthoredMethods else { return nil }
        guard let authored = model.surface.authoredStruct,
              let api = model.api.actions.first(where: { $0.compiledAction == action }) else { return nil }
        // A step inside a procedure takes what its procedure was passed, which the turn alone fixes. No binding carries it.
        if let turn = procedureTurn(of: action) { return (turn.turn.name, turn.turn.labels) }
        let name = api.swiftIdentifier.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        // A turn's parameter that takes a value an earlier turn returned has no binding: the step reads the value from the state.
        let handed = authored.process?.handed[name]?.compactMap { $0 }.count ?? 0
        guard let method = authored.actions[name], method.labels.count == program[action].bindings.count + handed else { return nil }
        return (name, method.labels)
    }

    /// The turn inside a procedure that `action` runs, and where the calls stand while the process waits at it.
    private func procedureTurn(of action: ActionID) -> (turn: GeneratedSurface.ProcessTurn, context: GeneratedSurface.ProcedureContext)? {
        guard let process = model.surface.authoredStruct?.process, let calls = process.procedures else { return nil }
        let formal = program[action].declaration.name
        guard let context = calls.contexts[formal], let turn = process.turns.first(where: { $0.action == formal }) else { return nil }
        return (turn, context)
    }

    /// A value a procedure call passed, as the author's method takes it: a Swift literal, or the process identifier `member`.
    private func authoredProcedureArgument(_ value: GeneratedSurface.ProcedureValue, member: String?) throws -> String {
        switch value {
        case .process:
            guard let member else { throw unsupported("a procedure argument that names a process outside a process family") }
            return member
        case .int(let number): return String(number)
        case .bool(let flag): return String(flag)
        case .string(let text): return String(reflecting: text)
        }
    }

    /// A value a procedure call passed, as the machine stores it in a slot or a frame field of type `type`.
    private func storedProcedureValue(_ value: GeneratedSurface.ProcedureValue, as type: CompiledValueType, member: String?) throws -> String {
        switch value {
        case .process:
            guard let member else { throw unsupported("a procedure argument that names a process outside a process family") }
            return member
        case .int(let number): return try literal(.integer(number), as: type)
        case .bool(let flag): return try literal(.boolean(flag), as: type)
        case .string(let text): return try literal(.string(text), as: type)
        }
    }

    /// What the procedure stack and each parameter slot hold after a turn that leads the process to `destination`, as the
    /// formal step leaves them. Each procedure and each step is awaited at one place, so the location alone fixes the
    /// frames and the slots: a location inside a procedure has the values the parser followed the calls to, and every
    /// other location, the process function's own steps and its end, has an empty stack and each slot's initial value.
    /// `key` is the process's entry in a family, nil for one process.
    private func procedureVariables(
        _ calls: GeneratedSurface.ProcedureCalls, process: GeneratedSurface.AuthoredStruct.Process,
        destination: String, member: String?, key: String?
    ) throws -> [VariableID: String] {
        let done = program.layout.controlLocations.first { $0.sourceName == CompilerControlSymbol.done.rawValue }
        let reached = try process.turns.compactMap { turn -> (location: ControlLocationID, context: GeneratedSurface.ProcedureContext)? in
            guard let context = calls.contexts[turn.action] else { return nil }
            return (try location(ofAction: turn.action), context)
        }
        let counterType = program.layout.variables.first { $0.declaration.origin == .programCounter }
            .flatMap { program.variableTypes[$0.id] }
        var values: [VariableID: String] = [:]
        for variable in program.layout.variables {
            let isStack = variable.declaration.origin == .procedureStack
            let slot = variable.declaration.origin == .compiler ? calls.initialSlots[variable.declaration.name] : nil
            guard isStack || slot != nil, let stored = program.variableTypes[variable.id] else { continue }
            var type = stored
            // The counter can store its members in another form than a slot does, for example an enum by its raw value.
            // So a variable whose keys are not the counter's keys takes the member itself as its key.
            var entry = key
            if key != nil {
                guard case .dictionary(let keys, let element) = stored else {
                    throw unsupported("a procedure variable without a process entry")
                }
                type = element
                if case .dictionary(let counterKeys, _)? = counterType, keys != counterKeys { entry = member }
            }
            func value(_ context: GeneratedSurface.ProcedureContext?) throws -> String {
                if isStack { return try procedureStack(context?.frames ?? [], type: type, done: done?.id, member: member) }
                let name = variable.declaration.name
                guard let held = context.map({ $0.slots[name] }) ?? slot else { throw unsupported("procedure slot '\(name)'") }
                return try storedProcedureValue(held, as: type, member: member)
            }
            let cases = try reached.map { "case .location\($0.location.ordinal): return \(try value($0.context))" }
            let chosen = """
                (try { () throws -> \(try swiftType(type)) in
                    switch \(destination) {
                    \(cases.joined(separator: "\n"))
                    default: return \(try value(nil))
                    }
                }())
                """
            let current = "state." + self.variable(variable.id)
            values[variable.id] = entry.map { "SwiftTLA._nativeFunctionUpdated(\(current), at: \($0), to: \(chosen))" } ?? chosen
        }
        return values
    }

    /// The procedure stack with `frames`, the newest first, as a sequence of frame records of type `type`.
    private func procedureStack(
        _ frames: [GeneratedSurface.ProcedureFrame], type: CompiledValueType, done: ControlLocationID?, member: String?
    ) throws -> String {
        guard case .array(let record) = type, let fields = record.recordFields else { throw unsupported("procedure stack type") }
        if frames.isEmpty { return "\(try swiftType(type))()" }
        let records = try frames.map { frame in
            let arguments = try fields.enumerated().map { index, field -> String in
                switch field.name {
                case CompilerControlSymbol.procedure.rawValue:
                    return try fieldLiteralArgument(.string(frame.procedure), as: field.type, type: record, index: index)
                case CompilerControlSymbol.programCounter.rawValue:
                    let target = try frame.returnAction.map { try location(ofAction: $0) } ?? done
                    guard let target else { throw unsupported("a procedure frame that returns to no location") }
                    return try fieldLiteralArgument(.controlLocation(target), as: field.type, type: record, index: index)
                default:
                    guard let held = frame.slots[field.name] else { throw unsupported("procedure frame field '\(field.name)'") }
                    if case .process = held {
                        return fieldArgument(try storedProcedureValue(held, as: field.type, member: member), type: record, index: index)
                    }
                    return try fieldLiteralArgument(try literalValue(held), as: field.type, type: record, index: index)
                }
            }
            return "\(try swiftType(record))(\(arguments.joined(separator: ", ")))"
        }
        return "[\(records.joined(separator: ", "))]"
    }

    private func literalValue(_ value: GeneratedSurface.ProcedureValue) throws -> CompiledValue {
        switch value {
        case .process: throw unsupported("a process identifier as a literal")
        case .int(let number): return .integer(number)
        case .bool(let flag): return .boolean(flag)
        case .string(let text): return .string(text)
        }
    }

    /// The key under which the position of the process that takes `action` is stored: what the turn's own entry guard reads.
    /// Nil for a model with one process, whose position is one value.
    private mutating func processKey(of action: CompiledAction, counter: VariableID) throws -> String? {
        var work = [action.body]
        while let node = work.popLast() {
            switch node {
            case .and(let left, let right):
                work.append(right)
                work.append(left)
            case .guard_(let value):
                guard value.operation == .equal, let position = value.children.first else { continue }
                if position.operation == .stateVariable(counter) { return nil }
                if position.children.count == 2, position.children[0].operation == .stateVariable(counter) {
                    return try expression(position.children[1])
                }
            default:
                continue
            }
        }
        throw unsupported("a process turn without the guard that reads its position")
    }

    /// The step of `action` as one call of the author's method on a copy of the author's struct.
    mutating func authoredStepBody(_ action: CompiledAction, configurationArguments: String) throws -> String? {
        guard let (name, labels) = authoredMethod(of: action.id) else { return nil }
        // A parameter that takes a value an earlier turn returned reads it where the formal step reads it: from the field
        // that turn returned, in the state before this turn. The process function's argument only lets it type-check.
        let handed = model.surface.authoredStruct?.process?.handed[name] ?? []
        var bindings = action.bindings.makeIterator()
        var takes: [String] = []
        // A step inside a procedure gets what the calls passed: a literal, or the process identifier, its only binding.
        let procedure = procedureTurn(of: action.id)
        let processMember = model.surface.authoredStruct?.process?.hasParameter == true
            ? action.bindings.first.map { binder($0.binder) } : nil
        let arguments = try labels.enumerated().map { index, label in
            let value: String
            if let procedure {
                guard procedure.context.arguments.indices.contains(index) else {
                    throw unsupported("a procedure step without a value for each parameter")
                }
                value = try authoredProcedureArgument(procedure.context.arguments[index], member: processMember)
            } else if index < handed.count, let source = handed[index] {
                value = "_handed\(index)"
                let read = "_model.`\(source.field)`"
                if source.indexed {
                    guard let member = action.bindings.first else { throw unsupported("a handed process value without its process") }
                    takes.append("let \(value) = SwiftTLA._handedValue(\(read)[\(binder(member.binder))])")
                } else {
                    takes.append("let \(value) = \(read)")
                }
            } else {
                guard let binding = bindings.next() else { throw unsupported("an authored step without a binding for each parameter") }
                value = binder(binding.binder)
            }
            return label.map { "\($0): \(value)" } ?? value
        }.joined(separator: ", ")
        // `_loaded` holds the state loaded once into the author's struct, which the caller passes.
        let fields = model.api.variables.map { "\($0.argumentLabel): _next.\($0.swiftIdentifier)" }.joined(separator: ", ")
        // What the successor snapshot holds for each variable outside State.
        var kept: [VariableID: String] = [:]
        // The requests a run made through `effects` become the state's list of requests, as the machine stores them.
        let effects = program.layout.variables.first { $0.declaration.name == TransitionEffectOperand.root }
        var rows = ""
        if let effects {
            guard case .array(let row) = program.variableTypes[effects.id], case .tuple(let rowFields) = row, rowFields.count == 2,
                  case .array(let operand) = rowFields[1] else { throw unsupported("invalid transition effect observation layout") }
            let lanes = ["lanes.tag", "lanes.integer", "SwiftTLA._authoredEffectText(lanes.string)", "lanes.boolean"]
            let argument = lanes.indices.map { fieldArgument(lanes[$0], type: operand, index: $0) }.joined(separator: ", ")
            let signature = fieldArgument("SwiftTLA._authoredEffectText(item.signature)", type: row, index: 0)
            rows = """
            let _rows = _effects.map { item in
                let _arguments = item.arguments.map { argument in
                    let lanes = argument._lanes
                    return \(try swiftType(operand))(\(argument))
                }
                return \(try swiftType(row))(\(signature), \(fieldArgument("_arguments", type: row, index: 1)))
            }
            """
            kept[effects.id] = "_rows"
        }
        // A turn of a process runs only where its process stands at it. The author's process function then says where the
        // process goes: the machine asks it with the turn's result.
        var entry = "", destination = "", call = "try SwiftTLA._authoredStep($0.`\(name)`(\(arguments)))"
        if let counter = program.layout.variables.first(where: { $0.declaration.origin == .programCounter }),
           let process = model.surface.authoredStruct?.process {
            let slot = "state." + variable(counter.id)
            if let index = process.turns.firstIndex(where: { $0.name == name }) {
                let here = "_ControlLocation.location\(try location(ofAction: process.turns[index].action).ordinal)"
                let member = process.hasParameter ? action.bindings.first.map { binder($0.binder) } : nil
                let key = try processKey(of: action, counter: counter.id)
                let standing = key.map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(slot)))" } ?? slot
                entry = "guard SwiftTLA._nativeEqual(\(standing), \(here)) else { return [] }"
                let argument = member.map { (process.label.map { $0 + ": " } ?? "") + $0 } ?? ""
                entry += "\nlet _process: @Sendable () async throws -> Void = "
                    + "{ try await \(model.surface.typeName).`\(process.name)`(\(argument)) }"
                let after = "try Self._turnLocation(Self._processControl.next(after: \(index), running: _process))"
                let afterValue = "try Self._turnLocation(Self._processControl.next(after: \(index), result: _value, running: _process))"
                func afterHanding(_ result: String) -> String {
                    "try Self._turnLocation(Self._processControl.next(after: \(index), handing: \(result), running: _process))"
                }
                let next: String
                switch process.turns[index].result {
                case .unit:
                    next = after
                case .boolean:
                    entry += "\nvar _turn: SwiftTLA.TLAValue.BooleanLiteralType = false"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "try { (_value: SwiftTLA.TLAValue.BooleanLiteralType) throws -> _ControlLocation in \(afterValue) }(_turn)"
                case .progressUnit:
                    entry += "\nvar _turn = SwiftTLA.Progress<Void>.pending"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "try { () throws -> _ControlLocation in if case .pending = _turn { return \(here) }; return \(after) }()"
                case .progressBoolean:
                    entry += "\nvar _turn = SwiftTLA.Progress<SwiftTLA.TLAValue.BooleanLiteralType>.pending"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "try { () throws -> _ControlLocation in "
                        + "guard case .completed(let _value) = _turn else { return \(here) }; return \(afterValue) }()"
                case .value:
                    // The value waits in the state for the next turn, and the process function branches on nothing about it.
                    call = "_ = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = afterHanding("true")
                case .optionalValue:
                    entry += "\nvar _turn = false"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments))) != nil"
                    next = afterHanding("_turn")
                case .optionalBoolean:
                    // The process function tests the value at once, so each of nil, true and false leads its own way.
                    entry += "\nvar _turn: SwiftTLA.TLAValue.BooleanLiteralType? = nil"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "try { (_value: SwiftTLA.TLAValue.BooleanLiteralType?) throws -> _ControlLocation in \(afterValue) }(_turn)"
                case .progressValue:
                    entry += "\nvar _turn = false"
                    call = "_turn = try SwiftTLA._completed($0.`\(name)`(\(arguments)))"
                    next = "try { () throws -> _ControlLocation in if !_turn { return \(here) }; return \(afterHanding("true")) }()"
                }
                destination = "let _to: _ControlLocation = \(next)"
                kept[counter.id] = key.map { "SwiftTLA._nativeFunctionUpdated(\(slot), at: \($0), to: _to)" } ?? "_to"
                // The procedure stack and the parameter slots follow the location the turn leads to.
                if let calls = process.procedures {
                    kept.merge(try procedureVariables(calls, process: process, destination: "_to", member: processMember, key: key)) { $1 }
                }
            } else {
                kept[counter.id] = slot
                // A step that is no turn of the process leaves its calls as they are.
                if let calls = process.procedures {
                    for variable in program.layout.variables where variable.declaration.origin == .procedureStack
                        || (variable.declaration.origin == .compiler && calls.initialSlots[variable.declaration.name] != nil) {
                        kept[variable.id] = "state." + self.variable(variable.id)
                    }
                }
            }
        }
        let hidden = try program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map { field in
            guard let value = kept[field.id] else { throw unsupported("state outside State in a machine that runs the author's methods") }
            return ", \(variable(field.id)): \(value)"
        }.joined()
        let successor = "Snapshot(state: State(\(fields))\(hidden))"
        let visitor = effects == nil ? ") { _next in" : ", effects: { _next, _effects in"
        // A method that asks `isEnabled(.action(...))` gets the machine's answer for the state the step starts from.
        let asks = program.behavior.enabledActionDependencies[action.id]?.isEmpty == false
        var opening = asks ? ["try SwiftTLA._withAuthoredEnabledness({ (_action: Action) in "
            + "try Self(execution: state\(configurationArguments)).isEnabled(_action) }) {"] : []
        // `Checking.level` in the author's method reads the level of the state the step starts from, from the checking context.
        if model.surface.authoredStruct?.readsCheckingLevel == true {
            opening.insert("try SwiftTLA._withCheckingLevel(context) {", at: 0)
        }
        return """
        \(entry)
        let _model = try _loaded.get()
        \(takes.joined(separator: "\n"))
        var emitted = SwiftTLA._nativeCandidateSet(Snapshot.self)
        var yields = SwiftTLA._nativeBranchYieldBuffer(context)
        defer { SwiftTLA._nativePublishBranchYields(&context, yields) }
        \(opening.joined(separator: "\n"))
        try SwiftTLA._forEachAuthoredSuccessor(of: _model, { \(call) }\(visitor)
            \(rows)
            \(destination)
            let candidate = \(successor)
            let retained = SwiftTLA._nativeInsertCandidate(&emitted, candidate)
            SwiftTLA._nativeAppendBranchYield(&yields, arm: nil, retained: retained)
            if retained { try visit(candidate) }
        }\(effects == nil ? "" : ")")
        \(opening.map { _ in "}" }.joined(separator: "\n"))
        return []
        """
    }

    mutating func successorFunction(_ action: CompiledAction, api: GeneratedMachineAPI.Action, configurationParameters: String, configurationArguments: String, body stepBody: StepBody?) throws -> DeclSyntax {
        let fieldArgument = fieldIdentityArgument(action.id)
        let parameters: String
        if let fieldArgument {
            parameters = fieldArgument.parameter
        } else {
            parameters = try action.bindings.map { binding in
                "\(binder(binding.binder)): \(try swiftType(program.bindingTypes[binding.binder]!))"
            }.joined(separator: ", ")
        }
        let arguments = action.bindings.map { "\(binder($0.binder)): \(binder($0.binder))" }.joined(separator: ", ")
        let single = action.body.emitsAtMostOneCandidate
        let origin = branchLocations.isEmpty ? "nil" : "updates.arm"
        let recordSingle = "SwiftTLA._nativeAppendBranchYield(&yields, arm: \(origin), retained: true)"
        let emit = single ? recordSingle + "\ntry visit(updates.applying(to: state))" : """
        let candidate = \(convertsAuthoredStorage ? "try " : "")updates.applying(to: state)
        let retained = SwiftTLA._nativeInsertCandidate(&emitted, candidate)
        SwiftTLA._nativeAppendBranchYield(&yields, arm: \(origin), retained: retained)
        if retained { try visit(candidate) }
        """
        // The step body runs on copies of the variables it writes; the successor is built from them.
        let body = try stepBody.map { stepBody in
            if stepBody.usesTypedState {
                let forwarded = fieldArgument.map { ", \($0.forwardedArgument)" } ?? ""
                let checking = stepBody.usesContext ? ", checking: &context" : ""
                return """
                var _typedState = state.state
                do {
                    guard try Self.\(stepBodyName(action.id))(&_typedState\(forwarded)\(checking)) else { return [] }
                } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
                    return [failure]
                }
                defer { SwiftTLA._nativePublishSingleBranchYield(&context, arm: nil) }
                try visit(Snapshot(state: _typedState))
                return []
                """
            }
            let copies = try stepBody.variables.filter(\.writes).map { "var \(variable($0.id)) = \(try stateValue($0.id))" }
            let call = try stepBodyCall(stepBody, action: action, value: { id, writes in
                try writes ? variable(id) : stateValue(id)
            }, context: "context", arm: "_arm")
            let successor = try executionState { try stepBody.written.contains($0) ? variable($0) : stateValue($0) }
            let locals = copies + (stepBody.tracksArm ? ["var _arm: \(nativeIntType)? = nil"] : [])
            return """
            \(locals.joined(separator: "\n"))
            do {
                guard \(call) else { return [] }
            } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
                return [failure]
            }
            defer {
                SwiftTLA._nativePublishSingleBranchYield(&context, arm: \(stepBody.tracksArm ? "_arm" : "nil"))
            }
            try visit(\(successor))
            return []
            """
        } ?? """
        \(single ? "" : "var emitted = SwiftTLA._nativeCandidateSet(Snapshot.self)")
        var yields = SwiftTLA._nativeBranchYieldBuffer(context)
        defer { SwiftTLA._nativePublishBranchYields(&context, yields) }
        return try _visitUpdates\(action.id.ordinal)(from: state\(arguments.isEmpty ? "" : ", " + arguments)\(configurationArguments), checking: &context) { updates in
            \(emit)
        }
        """
        // The author's step reads the struct its caller loaded once for the state.
        let authored = try authoredStepBody(action, configurationArguments: configurationArguments)
        let loaded = authored == nil ? "" : ", model _loaded: \(loadedModelType)"
        let start = "from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters)\(loaded)"
        return DeclSyntax(stringLiteral: """
        private static func _visitSuccessors\(action.id.ordinal)(\(start),
                                                      checking context: inout CheckingContext<CheckingRegisters>?,
                                                      _ visit: (Snapshot) throws -> Void) throws -> [NativeMachineEvaluationError] {
            \(authored ?? body)
        }
        """)
    }

    mutating func dispatchDeclarations(configurationArguments: String, bodies: [ActionID: StepBody]) throws -> [DeclSyntax] {
        let modeledCases = Set(model.api.actions.map {
            $0.swiftIdentifier.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        })
        let hasUnmodeledCases = !model.surface.authoredActionCases.isSubset(of: modeledCases)
        guard !model.api.actions.isEmpty else {
            let formalBody = hasUnmodeledCases ? " throw GeneratedMachineError.noMatchingSuccessor " : ""
            return try nativeDeclarations("""
            public func actionCandidates() throws -> [Action] { [] }
            public func enabledActions() throws -> [Action] { [] }
            public func successors() throws -> [(action: Action, machine: Self)] { [] }
            private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                          _ visit: (Action, Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) { false }
            private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                          _ visit: (Action, Self) throws -> \(nativeBoolType),
                                          onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) { false }
            public func formalCall(for action: Action) throws -> FormalActionCall {\(formalBody)}
            """)
        }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        var domainDeclarations: [DeclSyntax] = []
        var visitorCases: [String] = []
        var commitCases: [String] = []
        var formalCases: [String] = []
        var candidateEnumeration: [String] = []
        // Whether a candidate loop reads an `@In` domain from the author's struct.
        var candidatesLoadModel = false
        for api in model.api.actions {
            let action = program[api.compiledAction]
            var domainParameters: [String] = []
            var pattern: [String] = []
            var invocation: [String] = []
            var visitorValidations: [String] = []
            var commitValidations: [String] = []
            var actionArguments: [String] = []
            var formalArguments: [String] = []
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
                    formalArguments.append(try formalValue(name, type: type))
                    // The author's struct holds the state: the domain is the author's expression evaluated on it, in the
                    // order the machine offers values, and a sent argument is a member when the values contain it.
                    if let authored = try authoredDomain(binding, of: action, loaded: "_model") {
                        loadsModel = loadsModel || authored.readsModel
                        let membership = authored.membership(name)
                        visitorValidations.append("guard \(membership) else { return [] }")
                        commitValidations.append("guard \(membership) else { throw GeneratedMachineError.noMatchingSuccessor }")
                        invocation.append("\(name): \(name)")
                        loops += "for \(name) in \(authored.values) {\n"
                        closing += "}\n"
                        domainParameters.append("\(name): \(try swiftType(type))")
                        continue
                    }
                    var membership: String?
                    // A domain that holds an integer range is not built to test one argument.
                    if let plan = argumentMembership(of: binding) {
                        membership = try membershipSource(plan, candidate: name, type: type, state: "_execution.")
                    }
                    let domain: String
                    if case .set(let element) = binding.domain.resultType,
                       let recordMembers = try nominalSetElements(binding.domain, state: "_execution.") {
                        // Parse the domain once outside the nested visitor switch and candidate loops.
                        let helper = "_actionDomain\(binding.binder.ordinal)"
                        let generated = try fragments.declarations("""
                        private func \(helper)(\(domainParameters.joined(separator: ", "))) throws -> [\(try swiftType(element))] {
                            return \(recordMembers)
                        }
                        """)
                        guard generated.count == 1, !generated[0].hasError else {
                            throw unsupported("unparsable action domain for \(action.id.ordinal).\(binding.sourceName)")
                        }
                        domainDeclarations += generated
                        domain = "(try \(helper)(\(invocation.joined(separator: ", "))))"
                        if membership == nil {
                            membership = try nominalMembership(domain: domain, element: element, candidate: name, candidateType: type)
                        }
                    } else {
                        domain = try actionDomain(binding, state: "_execution.")
                        if membership != nil {
                            // Decided from the argument above.
                        } else if binding.literalMembers == nil, case .integerRange = binding.domain.operation {
                            let lower = try expression(binding.domain.children[0], state: "_execution.")
                            let upper = try expression(binding.domain.children[1], state: "_execution.")
                            membership = "(try SwiftTLA._nativeRangeContains(SwiftTLA._nativeIntegerRangeBounds(\(lower), \(upper)), \(name)))"
                        } else {
                            membership = binding.literalMembers == nil
                                ? "SwiftTLA._nativeSetContains(\(domain), \(name))"
                                : "SwiftTLA._nativeContains(\(domain), \(name))"
                        }
                    }
                    visitorValidations.append("guard \(membership!) else { return [] }")
                    commitValidations.append("guard \(membership!) else { throw GeneratedMachineError.noMatchingSuccessor }")
                    invocation.append("\(name): \(name)")
                    // A replay seed permutes candidate positions. A computed Set has
                    // process-local iteration order, while literal rows already have an order.
                    let candidates = binding.literalMembers == nil
                        ? "SwiftTLA._nativeSorted(\(domain), by: \(try ordering(type)))" : domain
                    loops += "for \(name) in \(candidates) {\n"
                    closing += "}\n"
                } else {
                    guard let members = binding.literalMembers, members.count == 1, let value = members.first else {
                        throw unsupported("a hidden action argument requires a literal singleton domain")
                    }
                    invocation.append("\(name): \(try literal(value, as: type))")
                    formalArguments.append(try formalLiteral(value))
                }
                domainParameters.append("\(name): \(try swiftType(type))")
            }
            if loadsModel {
                // The visitor takes the struct its caller loaded once for the state; `step` loads it for its one action.
                visitorValidations.insert("let _model = try _loaded.get()", at: 0)
                commitValidations.insert("let _model = try Self._authoredModel(_execution\(configurationArguments))", at: 0)
                candidatesLoadModel = true
            }
            let label = ".\(api.swiftIdentifier)" + (pattern.isEmpty ? "" : "(\(pattern.joined(separator: ", ")))")
            let formalName = action.renderedName
            formalCases.append("case \(label): return FormalActionCall(name: \(String(reflecting: formalName)), arguments: [\(formalArguments.joined(separator: ", "))])")
            let fieldArgument = fieldIdentityArgument(action.id)
            let visitorSetup = visitorValidations + (fieldArgument.map { [$0.capture] } ?? [])
            let arguments = fieldArgument.map { [$0.capturedArgument] } ?? invocation
            let visitorArguments = arguments.isEmpty ? "" : ", " + arguments.joined(separator: ", ")
            let stepLoaded = authoredMethod(of: action.id) == nil ? "" : ", model: _loaded"
            let visitorStart = "_execution\(visitorArguments)\(configurationArguments)\(stepLoaded)"
            visitorCases.append("""
            case \(label):
                \(visitorSetup.joined(separator: "\n"))
                return try Self._visitSuccessors\(action.id.ordinal)(from: \(visitorStart), checking: &context, visit)
            """)
            if let body = bodies[action.id], body.usesTypedState {
                let captured = fieldArgument.map { ", \($0.capturedArgument)" } ?? ""
                let checking = body.usesContext ? ", checking: &_typedContext" : ""
                let usesOriginalBuffer = model.fieldIdentityPlans[action.id]?.deferredCollectionWrites.isEmpty == false
                let state = usesOriginalBuffer ? "_execution._state" : "_typedState"
                let setup = (commitValidations + (fieldArgument.map { [$0.capture] } ?? [])).map { $0 + "\n    " }.joined()
                commitCases.append("""
                case \(label):
                    \(setup)\(usesOriginalBuffer ? "" : "var _typedState = _execution.state")
                    \(body.usesContext ? "var _typedContext: CheckingContext<CheckingRegisters>? = nil" : "")
                    guard try Self.\(stepBodyName(action.id))(&\(state)\(captured)\(checking)) else {
                        throw GeneratedMachineError.noMatchingSuccessor
                    }
                    \(usesOriginalBuffer ? "" : "_execution = Snapshot(state: _typedState)")
                    return true
                """)
            } else if let body = bodies[action.id] {
                // A value outside the action's domain has no successor, as on the visitor.
                // The machine's variables the step writes move into locals, and back after the step. A buffer
                // the step changes in place leaves `_execution` meanwhile, so the local is its only holder.
                let moves = try body.variables.filter(\.writes).map {
                    "var \(variable($0.id)) = \(try stateValue($0.id, prefix: "_execution."))"
                }
                let release = body.empties.isEmpty ? "" : try "_execution = " + executionState {
                    try body.empties[$0] ?? stateValue($0, prefix: "_execution.")
                }
                let store = try "_execution = " + executionState {
                    try body.written.contains($0) ? variable($0) : stateValue($0, prefix: "_execution.")
                }
                let call = try stepBodyCall(body, action: action, value: { id, writes in
                    try writes ? variable(id) : stateValue(id, prefix: "_execution.")
                }, payload: invocation, context: "context", arm: "_arm")
                let setup = commitValidations + moves + [release, "defer { \(store) }",
                    body.usesContext ? "var context: CheckingContext<CheckingRegisters>? = nil" : "",
                    body.tracksArm ? "var _arm: \(nativeIntType)? = nil" : ""].filter { !$0.isEmpty }
                commitCases.append("""
                case \(label):
                    \(setup.joined(separator: "\n"))
                    guard \(call) else {
                        throw GeneratedMachineError.noMatchingSuccessor
                    }
                    return true
                """)
            }
            let actionValue = ".\(api.swiftIdentifier)" + (actionArguments.isEmpty ? "" : "(\(actionArguments.joined(separator: ", ")))")
            candidateEnumeration.append("do {\n" + loops + "try visit(\(actionValue))\n" + closing + "}\n")
        }
        // A machine whose steps or candidates read the author's struct loads it once for each state it walks and hands it to
        // each action.
        let routesModel = candidatesLoadModel || model.api.actions.contains { authoredMethod(of: $0.compiledAction) != nil }
        let routedModel = routesModel ? "model _loaded: \(loadedModelType), " : ""
        let freshModel = routesModel ? "model: _loadedModel(), " : ""
        let walkedModel = routesModel ? "model: _loaded, " : ""
        let loadedModelFunction = routesModel ? """
        private func _loadedModel() -> \(loadedModelType) {
            Swift.Result(catching: { try Self._authoredModel(_execution\(configurationArguments)) })
        }
        """ : ""
        if hasUnmodeledCases {
            formalCases.append("default: throw GeneratedMachineError.noMatchingSuccessor")
            visitorCases.append("default: return []")
        }
        let formalForwarder = model.supportsPublicActions ? """
            try Self._formalCall(for: action)
        }
        fileprivate static func _formalCall(for action: Action) throws -> FormalActionCall {
        """ : ""
        let commitRouter = commitCases.isEmpty ? "" : """
        private mutating func _commitSelected(_ action: Action) throws -> \(nativeBoolType) {
            switch action {
                \(commitCases.joined(separator: "\n"))
                \(!hasUnmodeledCases && commitCases.count == model.api.actions.count ? "" : "default: return false")
            }
        }
        """
        let declarations = try fragments.declarations("""
        public func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                                    _ visit: (Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var run: CheckingContext<CheckingRegisters>? = context
            defer { context = run! }
            var found = false
            do {
                let failures = try _visitSuccessors(for: action, \(freshModel)checking: &run) { execution in
                    found = true
                    if try !visit(Self(execution: execution\(configurationArguments))) {
                        throw _StopSuccessorTraversal()
                    }
                }
                if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            } catch is _StopSuccessorTraversal {
            }
            return found
        }
        public func formalCall(for action: Action) throws -> FormalActionCall {
            \(formalForwarder)
            switch action {
                \(formalCases.joined(separator: "\n"))
            }
        }
        private func _successors(for action: Action) throws -> [Snapshot] {
            var context: CheckingContext<CheckingRegisters>?
            return try _successors(for: action, checking: &context)
        }
        private func _successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>?) throws -> [Snapshot] {
            var result: [Snapshot] = []
            let failures = try _visitSuccessors(for: action, \(freshModel)checking: &context) {
                SwiftTLA._appendNativeOutcome(&result, $0)
            }
            if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            return result
        }
        \(loadedModelFunction)
        private func _visitSuccessors(for action: Action, \(routedModel)checking context: inout CheckingContext<CheckingRegisters>?,
                                      _ visit: (Snapshot) throws -> Void) throws -> [NativeMachineEvaluationError] {
            switch action {
                \(visitorCases.joined(separator: "\n"))
            }
        }
        public func isEnabled(_ action: Action) throws -> \(nativeBoolType) {
            try SwiftTLA._nativeSendIsEnabled(_sendOutcome(for: action))
        }
        public func successors(for action: Action) throws -> [Self] {
            try SwiftTLA._nativeMap(_successors(for: action)) { execution in
                return Self(execution: execution\(configurationArguments))
            }
        }
        public func successor(for action: Action, matching target: Snapshot) throws -> Self? {
            var context: CheckingContext<CheckingRegisters>?
            var match: Self?
            do {
                let failures = try _visitSuccessors(for: action, \(freshModel)checking: &context) { execution in
                    if SwiftTLA._nativeEqual(execution, target) {
                        match = Self(execution: execution\(configurationArguments))
                        throw _StopSuccessorTraversal()
                    }
                }
                if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            } catch is _StopSuccessorTraversal {
                return match
            }
            return nil
        }
        private func _visitActionCandidates(\(routedModel)_ visit: (Action) throws -> Void) throws {
            \(candidatesLoadModel ? "let _model = try _loaded.get()" : "")
            \(candidateEnumeration.joined(separator: "\n"))
        }
        public func actionCandidates() throws -> [Action] {
            var result: [Action] = []
            try _visitActionCandidates(\(routesModel ? "model: _loadedModel()" : "")) { SwiftTLA._appendNativeOutcome(&result, $0) }
            return result
        }
        public func successors() throws -> [(action: Action, machine: Self)] {
            var context: CheckingContext<CheckingRegisters>?
            var result: [(action: Action, machine: Self)] = []
            _ = try _visitSuccessors(checking: &context) { action, machine in
                SwiftTLA._appendNativeOutcome(&result, (action, machine))
                return true
            }
            return result
        }
        private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                      _ visit: (Action, Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            try _visitSuccessors(checking: &context, visit, onEvaluationFailure: { action, reason in
                throw MachineActionEvaluationFailure(action: action, reason: reason)
            })
        }
        private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                      _ visit: (Action, Self) throws -> \(nativeBoolType),
                                      onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var found = false
            \(routesModel ? "let _loaded = _loadedModel()" : "")
            do {
                func _visitAction(_ action: Action) throws {
                    \(checksArrivalEvaluation ? "context?._prepareArrivalEvaluationAction()" : "")
                    var callbackFailed = false
                    var failures: [NativeMachineEvaluationError] = []
                    do {
                        failures = try _visitSuccessors(for: action, \(walkedModel)checking: &context) { execution in
                            found = true
                            do {
                                if try !visit(action, Self(execution: execution\(configurationArguments))) {
                                    throw _StopSuccessorTraversal()
                                }
                            } catch {
                                callbackFailed = true
                                throw error
                            }
                        }
                    } catch let reason as NativeMachineEvaluationError where !callbackFailed && SwiftTLA._nativeIsModelEvaluationFailure(reason) {
                        SwiftTLA._appendNativeOutcome(&failures, reason)
                    } catch {
                        throw error
                    }
                    \(checksArrivalEvaluation ? """
                    if !SwiftTLA._nativeIsEmpty(failures), let arrival = context?._arrivalEvaluationFailure(action: action, failures: failures) {
                        throw arrival
                    }
                    """ : "")
                    for reason in failures {
                        if try !onEvaluationFailure(action, reason) {
                            throw _StopSuccessorTraversal()
                        }
                    }
                }
                try _visitActionCandidates(\(walkedModel)_visitAction)
            } catch is _StopSuccessorTraversal {
            }
            return found
        }
        public func enabledActions() throws -> [Action] {
            try SwiftTLA._nativeFilter(actionCandidates()) { try isEnabled($0) }
        }
        private func _sendOutcome(for action: Action) throws -> SwiftTLA._NativeSendOutcome<Snapshot> {
            var context: CheckingContext<CheckingRegisters>?
            return try SwiftTLA._nativeCollectSendOutcome { visit in
                try _visitSuccessors(for: action, \(freshModel)checking: &context, visit)
            }
        }
        private mutating func _applySelected(_ action: Action) throws {
            let next = try SwiftTLA._nativeSelectedSendOutcome(_sendOutcome(for: action), missing: .noMatchingSuccessor, ambiguous: .ambiguousAction)
            _execution = next
        }
        \(commitRouter)
        """)
        return declarations + domainDeclarations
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
        declarations += try fragments.declarations("public static var hasActionConstraint: \(nativeBoolType) { \(program.behavior.actionConstraint != nil) }")
        // The check report names the constraints that limited the search.
        for (names, property) in [(model.surface.authoredStruct?.stateConstraintNames ?? [], "stateConstraintNames"),
                                  (model.surface.authoredStruct?.actionConstraintNames ?? [], "actionConstraintNames")]
            where !names.isEmpty {
            let list = names.map { String(reflecting: $0) }.joined(separator: ", ")
            declarations += try fragments.declarations("public static var \(property): [\(nativeStringType)] { [\(list)] }")
        }
        if let constraint = program.behavior.constraint {
            // A model that steps through its methods checks the author's own `@Constraint` properties.
            let body: String
            if let authored = authoredClaimBody(properties: model.surface.authoredStruct?.constraints ?? [], of: constraint,
                configurationArguments: arguments) {
                body = authored
            } else {
                body = try projectingStateOnce { emitter in try emitter.expression(constraint.expression) }
            }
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
        if let actionConstraint = program.behavior.actionConstraint {
            // A model that steps through its methods calls the author's own `@ActionConstraint` methods.
            let body: String
            if let authored = authoredActionConstraintBody(methods: model.surface.authoredStruct?.actionConstraints ?? [],
                of: actionConstraint, configurationArguments: arguments) {
                body = authored
            } else {
                let previousCheckingContextName = checkingContextName
                checkingContextName = "context"
                body = try projectingTransitionOnce(expression: { emitter in try emitter.expression(actionConstraint.expression) })
                checkingContextName = previousCheckingContextName
            }
            declarations += try fragments.declarations("""
            private static func _actionConstraintHolds(in state: Snapshot, nextState: Snapshot,
                checking context: inout CheckingContext<CheckingRegisters>?\(configurationParameters)) throws -> \(nativeBoolType) {
                \(body)
            }
            public func satisfiesActionConstraint(to successor: Self,
                checking context: inout CheckingContext<CheckingRegisters>) throws -> \(nativeBoolType) {
                var run: CheckingContext<CheckingRegisters>? = context
                defer { context = run! }
                return try Self._actionConstraintHolds(in: _execution, nextState: successor._execution,
                    checking: &run\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("""
            public func satisfiesActionConstraint(to successor: Self,
                checking context: inout CheckingContext<CheckingRegisters>) throws -> \(nativeBoolType) { true }
            """)
        }
        // Whether a claim of a group reads the author's struct, which the group then loads once for the state.
        var invariantsLoadModel = false
        for invariant in program.behavior.invariants {
            let ordinal = invariant.id.ordinal
            let signature = "private static func _invariant\(ordinal)(in state: Snapshot, atLevel level: \(nativeIntType)"
                + "\(configurationParameters)) throws -> \(nativeBoolType)"
            var call = "_invariant\(ordinal)(in: _execution, atLevel: level\(arguments))"
            // A model that steps through its methods checks the author's own property, with `Checking.level` at `level`.
            // A claim the reader did not record keeps the generated evaluation, which reads the level from `level` too.
            if let value = authoredClaimValue(property: model.surface.authoredStruct?.invariants[invariant.name],
                enabledActions: invariant.predicate.enabledActions, configurationArguments: arguments, level: "level") {
                // The claim reads the struct its caller loaded. The initial states, which have the state alone, load it here.
                if program.behavior.initialInvariant == invariant.id {
                    declarations += try fragments.declarations("""
                    \(signature) {
                        let _model = try Self._authoredModel(state\(arguments))
                        return try Self._invariant\(ordinal)(in: state, model: _model, atLevel: level\(arguments))
                    }
                    """)
                }
                declarations += try fragments.declarations("""
                private static func _invariant\(ordinal)(in state: Snapshot, model _model: \(model.surface.typeName),
                    atLevel level: \(nativeIntType)\(configurationParameters)) throws -> \(nativeBoolType) {
                    return \(value)
                }
                """)
                call = "_invariant\(ordinal)(in: _execution, model: _loaded.get(), atLevel: level\(arguments))"
                invariantsLoadModel = true
            } else {
                let previousCheckingLevelName = checkingLevelName
                checkingLevelName = "level"
                defer { checkingLevelName = previousCheckingLevelName }
                let statements = try invariantStatements(invariant.predicate.expression).flatMap {
                    fragments.statements($0).map { $0.with(\.leadingTrivia, .newline) }
                }
                declarations.append(DeclSyntax(try FunctionDeclSyntax("\(raw: signature)") { CodeBlockItemListSyntax(statements) }))
            }
            checks.append(
                "if SwiftTLA._nativeSetContains(checking, .\(propertyCases[invariant.id]!)), try !Self.\(call) "
                + "{ SwiftTLA._appendNativeOutcome(&result, .\(propertyCases[invariant.id]!)) }")
        }
        if invariantsLoadModel { checks.insert(loadedModel(of: "_execution", arguments), at: 0) }
        declarations += try fragments.declarations("""
        public static var invariantProperties: [Property] { [\(program.behavior.invariants.map { ".\(propertyCases[$0.id]!)" }.joined(separator: ", "))] }
        public func violatedInvariants(\(checking), atLevel level: \(nativeIntType)) throws -> [Property] {
            \(checks.isEmpty ? "return []" : "var result: [Property] = []\n" + checks.joined(separator: "\n") + "\nreturn result")
        }
        """)
        var reachabilityChecks: [String] = []
        var reachabilityLoadsModel = false
        for property in program.behavior.reachabilityProperties {
            let ordinal = property.id.ordinal
            let signature = "private static func _reachable\(ordinal)(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType)"
            var call = "_reachable\(ordinal)(in: _execution\(arguments))"
            if let value = authoredClaimValue(property: model.surface.authoredStruct?.reachable[property.name],
                enabledActions: property.predicate.enabledActions, configurationArguments: arguments) {
                // The claim reads the struct its caller loaded.
                declarations += try fragments.declarations("""
                private static func _reachable\(ordinal)(in state: Snapshot, model _model: \(model.surface.typeName)\(configurationParameters))
                    throws -> \(nativeBoolType) {
                    return \(value)
                }
                """)
                call = "_reachable\(ordinal)(in: _execution, model: _loaded.get()\(arguments))"
                reachabilityLoadsModel = true
            } else {
                let body = try projectingStateOnce { emitter in try emitter.expression(property.predicate.expression) }
                declarations += try fragments.declarations("\(signature) {\n\(body)\n}")
            }
            reachabilityChecks.append(
                "if SwiftTLA._nativeSetContains(checking, .\(propertyCases[property.id]!)), try Self.\(call) "
                + "{ SwiftTLA._appendNativeOutcome(&result, .\(propertyCases[property.id]!)) }")
        }
        if reachabilityLoadsModel { reachabilityChecks.insert(loadedModel(of: "_execution", arguments), at: 0) }
        declarations += try fragments.declarations("""
        public static var reachabilityProperties: [Property] { \
        [\(program.behavior.reachabilityProperties.map { ".\(propertyCases[$0.id]!)" }.joined(separator: ", "))] }
        public func matchedReachabilityProperties(\(checking)) throws -> [Property] {
            \(reachabilityChecks.isEmpty ? "return []" : "var result: [Property] = []\n" + reachabilityChecks.joined(separator: "\n") + "\nreturn result")
        }
        """)
        var temporalProperties: [String] = []
        let captures = machineCaptures.joined(separator: ", ")
        let captureList = captures.isEmpty ? "" : "[\(captures)] "
        for property in program.behavior.temporalProperties {
            // A machine that loads the author's struct checks the author's own property. Only a machine on the generated
            // step, which goes with that step, evaluates the compiled predicates.
            if model.loadsAuthoredState {
                let (declaration, check) = try authoredTemporalProperty(property,
                    configurationParameters: configurationParameters, arguments: arguments)
                declarations += try fragments.declarations(declaration)
                temporalProperties.append(check)
                continue
            }
            let boundNames = property.bindings.map { binder($0.binder) }
            let boundParameters = try property.bindings.map {
                ", \(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))"
            }.joined()
            let boundArguments = boundNames.map { ", \($0): \($0)" }.joined()
            let propertyCaptures = machineCaptures + boundNames
            let propertyCaptureList = propertyCaptures.isEmpty ? "" : "[\(propertyCaptures.joined(separator: ", "))] "
            var index = 0
            let predicates = try property.expression.map { query in
                let function = "_temporal\(property.id.ordinal)_\(index)"
                index += 1
                declarations += try fragments.declarations("""
                private static func \(function)(in state: Snapshot, nextState: Snapshot\(configurationParameters)\(boundParameters)) throws -> \(nativeBoolType) {
                    \(try projectingTransitionOnce(expression: { emitter in try emitter.expression(query.expression) }))
                }
                """)
                return fragments.insert("{ \(propertyCaptureList)state, nextState in try Self.\(function)(in: state, nextState: nextState\(arguments)\(boundArguments)) }")
            }
            func condition(_ value: TemporalCondition<String>) -> String {
                fragments.insert(Self.temporalSource(value))
            }
            if property.bindings.isEmpty {
                let propertyCase = propertyCases[property.id]!
                temporalProperties.append("if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) { "
                    + "result[.\(propertyCase)] = \(condition(predicates)) }")
            } else {
                let name = "_temporalMembers\(property.id.ordinal)"
                let loops = try property.bindings.map { binding in
                    "for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {"
                }.joined(separator: "\n")
                temporalProperties.append("""
                if SwiftTLA._nativeSetContains(checking, .\(propertyCases[property.id]!)) {
                var \(name): [TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType)>] = []
                \(loops)
                SwiftTLA._appendNativeOutcome(&\(name), \(condition(predicates)))
                \(String(repeating: "}\n", count: property.bindings.count))
                result[.\(propertyCases[property.id]!)] = .all(\(name))
                }
                """)
            }
        }
        let unsupportedRefinements = program.refinements.filter { !supportsNativeRefinement($0) }.map {
            "if SwiftTLA._nativeSetContains(checking, .\(propertyCases[$0.id]!)) { "
                + "throw ExplorationError.unsupportedRefinement(\(String(reflecting: $0.name))) }"
        }.joined(separator: "\n")
        let conditionType = "TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType)>"
        let propertyBody = unsupportedRefinements + "\n" + (temporalProperties.isEmpty ? "return [:]" :
            "var result: [Property: \(conditionType)] = [:]\n" + temporalProperties.joined(separator: "\n") + "\nreturn result")
        declarations += try fragments.declarations("""
        public func temporalProperties(\(checking)) throws -> [Property: \(conditionType)] {
            \(propertyBody)
        }
        """)
        declarations += try fairnessDeclarations(program.behavior.fairness,
            methodName: "fairnessConditions", suffix: "Default",
            configurationParameters: configurationParameters, arguments: arguments,
            captureList: captureList)
        for (index, profile) in program.behavior.fairnessProfiles.enumerated() {
            declarations += try fairnessDeclarations(profile.fairness,
                methodName: "_fairnessProfile\(index)Conditions", suffix: "Profile\(index)",
                configurationParameters: configurationParameters, arguments: arguments,
                captureList: captureList)
        }
        if let assume = program.behavior.assume {
            // A model that steps through its methods checks the author's own `@Assumption` properties.
            let body: String
            if let authored = authoredClaimBody(properties: model.surface.authoredStruct?.assumptions ?? [], of: assume,
                configurationArguments: arguments) {
                body = authored
            } else {
                body = try projectingStateOnce { emitter in try emitter.expression(assume.expression) }
            }
            declarations += try fragments.declarations("""
            private static func _assumptionsHold(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(body)
            }
            public func assumptionsHold() throws -> \(nativeBoolType) {
                try Self._assumptionsHold(in: _execution\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("public func assumptionsHold() throws -> \(nativeBoolType) { true }")
        }
        return declarations
    }

    private mutating func fairnessDeclarations(
        _ conditions: [CompiledFairnessCondition], methodName: String, suffix: String,
        configurationParameters: String, arguments: String, captureList: String
    ) throws -> [DeclSyntax] {
        let fragments = expressionFragments ?? NativeExpressionFragments()
        var declarations: [DeclSyntax] = []
        var fairness: [String] = []
        var configuredFairness: [String] = []
        for (index, condition) in conditions.enumerated() {
            let name: String
            let matcher: String
            let changes: String
            if condition.projection != nil || condition.preserved != nil {
                let (projections, (changed, preserved)) = try projectingTransitionOnce { emitter in
                    let changed = try condition.projection.map {
                        "\(try emitter.expression($0)) != \(try emitter.expression($0, state: "nextState."))"
                    } ?? "state != nextState"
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
                private static func \(function)(in state: Snapshot, nextState: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                    \(body)
                }
                """)
                changes = "{ \(captureList)state, nextState in try Self.\(function)(in: state, nextState: nextState\(arguments)) }"
            } else {
                changes = "nil"
            }
            switch condition.scope {
            case .next:
                name = "Next"
                matcher = "{ _ in true }"
            case .action(let id):
                let action = model.api.actions.first { $0.compiledAction == id }!
                name = program[id].renderedName
                matcher = "{ action in if case .\(action.swiftIdentifier) = action { return true }; return false }"
            case .actionGroup(let ids):
                name = ids.map { program[$0].renderedName }.joined(separator: " or ")
                let cases = ids.map { id -> String in
                    let action = model.api.actions.first { $0.compiledAction == id }!
                    return "if case .\(action.swiftIdentifier) = action { return true }"
                }.joined(separator: "; ")
                matcher = "{ action in \(cases); return false }"
            case .actionCall(let call):
                let action = model.api.actions.first { $0.compiledAction == call.action }!
                // The resolved call lists its arguments in the order of the action's parameters.
                let arguments = try zip(action.bindings, call.arguments).compactMap { binding, value -> String? in
                    guard binding.isPublic else { return nil }
                    return "\(binding.swiftIdentifier): \(try literal(value, as: program.bindingTypes[binding.binder]!))"
                }
                let value = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                name = FormalActionCall(
                    name: program[call.action].renderedName,
                    arguments: try call.arguments.map { try $0.rendered(using: program.layout) }
                ).description
                matcher = "{ \(captureList)action in action == \(value) }"
            case .eachAction(let id):
                let action = model.api.actions.first { $0.compiledAction == id }!
                let bindings = program[id].bindings
                var loops: [String] = []
                var arguments: [String] = []
                for binding in bindings {
                    loops.append("for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {")
                    let apiBinding = action[binding.binder]
                    if apiBinding.isPublic {
                        arguments.append("\(apiBinding.swiftIdentifier): \(binder(binding.binder))")
                    }
                }
                let value = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                configuredFairness.append(loops.joined(separator: "\n") + "\n" + """
                let _action: Action = \(value)
                _fairness.append((name: try formalCall(for: _action).description,
                    isStrong: \(condition.isStrong), matches: { [ _action ] in $0 == _action }, changes: \(changes)))
                """ + String(repeating: "\n}", count: loops.count))
                continue
            case .eachActionGroup(let group):
                let catalog = program.behavior.actions
                let actor = catalog[group.population]
                let outer = binder(actor.binder)
                var members: [String] = []
                for member in group.members {
                    let action = model.api.actions.first { $0.compiledAction == member.action }!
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
                    _fairness.append((name: try _actions.map { try formalCall(for: $0).description }.joined(separator: " or "),
                        isStrong: \(condition.isStrong), matches: { [ _actions ] in _actions.contains($0) }, changes: \(changes)))
                }
                """)
                continue
            }
            fairness.append("(name: \(String(reflecting: name + (condition.projection == nil ? "" : " [projection \(index)]"))), isStrong: \(condition.isStrong), matches: \(matcher), changes: \(changes))")
        }
        declarations += try fragments.declarations("""
        \(methodName == "fairnessConditions" ? "public" : "fileprivate") func \(methodName)() throws -> [MachineFairnessCondition<Snapshot, Action>] {
            \(configuredFairness.isEmpty ? "let" : "var") _fairness: [(name: \(nativeStringType), isStrong: \(nativeBoolType), matches: @Sendable (Action) -> \(nativeBoolType), changes: (@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType))?)] = [\(fairness.joined(separator: ",\n"))]
            \(configuredFairness.joined(separator: "\n"))
            return _fairness.sorted { $0.name < $1.name }
        }
        """)
        return declarations
    }

}

// These reads have already evaluated. Distinct slots can share one compatibility check.
private func capturedWriteGroup(_ root: IRAction, in program: IRProgram)
    -> [(target: VariableID, binding: BinderID)]? {
    guard case .and = root else { return nil }
    var pending = [root]
    var writes: [(target: VariableID, binding: BinderID)] = []
    var targets: Set<VariableID> = []
    while let node = pending.popLast() {
        switch node {
        case .and(let left, let right):
            pending.append(right)
            pending.append(left)
        case .guard_(let guardValue) where guardValue.booleanConstant == true && guardValue.authoredArmOffset == nil:
            continue
        case .assign(let target, let value):
            guard case .boundValue(let binding) = value.operation, value.children.isEmpty,
                  program.bindingTypes[binding] == value.resultType, program.variableTypes[target] == value.resultType,
                  !program.layout.parameters.contains(where: { $0.binder == binding }),
                  targets.insert(target).inserted else { return nil }
            writes.append((target, binding))
        default: return nil
        }
    }
    return writes.count > 1 ? writes : nil
}

struct CompactOperand {
    let syntax: ExprSyntax
    let tokens: [String]
    var source: String { syntax.description }

    init(_ source: String, fragments: NativeExpressionFragments? = nil) {
        syntax = NativeExpressionFragments.parse(source, fragments: fragments)
        tokens = syntax.tokens(viewMode: .sourceAccurate).map(\.text)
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

/// The first thing in an action that stops its step from being one straight line.
package enum TreeStepReason: Hashable, Sendable {
    /// An `Either`: each arm is its own outcome.
    case either
    /// One conjunction assigns the named field twice. The two values must be compared.
    case fieldWrittenTwice(String)
    /// A choice that has a write, a binding or an authored arm before it, or a conjunct after it.
    case choiceNotFirst
    /// A guard that is the constant `false`.
    case constantFalseGuard
    /// A guard or condition that reads a binding whose value is a literal.
    case predicateReadsLiteralBinding
    /// The same binding is defined at two places.
    case bindingDefinedTwice
}

enum StepShape {
    case straightLine([CompactStep])
    case tree(TreeStepReason)
}

enum StepPath {
    /// A straight line whose collection writes change the collection in its own buffer.
    case inPlace([CompactStep], CollectionWrite)
    /// `commits`: the line has one outcome at most, so `send` runs it on the machine's own state.
    case straightLine([CompactStep], commits: Bool)
    case tree(TreeStepReason)
}

/// The declaration the machine emits for the step of one action.
enum StepImplementation {
    case fieldIdentity(NativeFieldIdentityPlan)
    /// One body that writes the variables it is given.
    case body([CompactStep])
    /// A visitor that collects each outcome as `_Updates`: over one straight line, or over a tree when nil.
    case updates([CompactStep]?)
}

enum CompactStep {
    case binding(IRDefinition, IRExpr, [BinderID])
    case write(VariableID, IRExpr, [BinderID])
    case predicate(IRExpr, [BinderID])
    case condition(IRExpr, [BinderID])
    case otherwise, end
    case choice(BinderID, IRExpr)

    var writeTarget: VariableID? {
        if case .write(let id, _, _) = self { return id }
        return nil
    }

    /// Whether an operand of the step asks whether an action is enabled.
    var readsEnabledness: Bool {
        let root: IRExpr
        switch self {
        case .binding(_, let value, _), .write(_, let value, _), .predicate(let value, _), .condition(let value, _),
             .choice(_, let value): root = value
        case .otherwise, .end: return false
        }
        var pending = [root]
        var seen: Set<IRExpr> = []
        while let node = pending.popLast() {
            guard seen.insert(node).inserted else { continue }
            if case .enabledAction = node.operation { return true }
            pending.append(contentsOf: node.children)
        }
        return false
    }
}

extension SwiftEmitter {
    /// The actions the machine implements: its public actions, and those whose enabledness it reads.
    var emittedActions: [CompiledAction] {
        let ids = Set(model.api.actions.map(\.compiledAction)).union(enabledActionIDs)
        return program.behavior.actions.filter { ids.contains($0.id) }
    }

    /// Whether the machine declares `_Updates`. Only the visitors that collect outcomes use it, and an action that
    /// steps through the author's method has no visitor.
    var needsUpdateType: Bool {
        emittedActions.contains {
            guard authoredMethod(of: $0.id) == nil else { return false }
            if case .updates = stepImplementation(of: $0) { return true } else { return false }
        }
    }

    func stepImplementation(of action: CompiledAction) -> StepImplementation {
        if let plan = model.fieldIdentityPlans[action.id] { return .fieldIdentity(plan) }
        if let steps = inlineSteps(of: action) { return .body(steps) }
        guard case .straightLine(let steps, _) = stepPath(for: action) else { return .updates(nil) }
        return .updates(steps)
    }
}

extension StepShape {
    /// Reads `body` as one straight line of steps, or gives the first reason it has to be a tree of outcomes.
    static func read(_ body: IRAction, in layout: DeclTable) -> StepShape {
        enum Segment {
            case visit(IRAction, [BinderID])
            case otherwise(Set<VariableID>)
            case end
        }
        var pending: [Segment] = [.visit(body, [])]
        var steps: [CompactStep] = []
        var targets: Set<VariableID> = []
        var thenTargets: [Set<VariableID>] = []
        var declared: Set<BinderID> = []
        // Keep a control boundary for a condition Swift could fold from a local literal.
        // Otherwise a valid disabled action can generate an unreachable-statement error.
        var literalBindings: Set<BinderID> = []
        func readsLiteralBinding(_ root: IRExpr) -> Bool {
            guard !literalBindings.isEmpty else { return false }
            var pending = [root]
            var seen: Set<IRExpr> = []
            while let node = pending.popLast() {
                guard seen.insert(node).inserted else { continue }
                if case .boundValue(let id) = node.operation, literalBindings.contains(id) { return true }
                pending.append(contentsOf: node.children)
            }
            return false
        }
        var canStartChoice = true
        func name(_ target: VariableID) -> String { layout.variables[target.ordinal].declaration.name }
        while let segment = pending.popLast() {
            switch segment {
            case .otherwise(let incoming):
                thenTargets.append(targets)
                targets = incoming
                steps.append(.otherwise)
            case .end:
                targets.formUnion(thenTargets.removeLast())
                steps.append(.end)
            case .visit(let node, let scope):
                switch node {
                case .assign(let target, let value):
                    guard targets.insert(target).inserted else { return .tree(.fieldWrittenTwice(name(target))) }
                    if value.operation != .stateVariable(target) {
                        steps.append(.write(target, value, scope))
                        canStartChoice = false
                    }
                case .unchanged(let target):
                    guard targets.insert(target).inserted else { return .tree(.fieldWrittenTwice(name(target))) }
                case .guard_(let predicate):
                    guard predicate.booleanConstant != false else { return .tree(.constantFalseGuard) }
                    guard !readsLiteralBinding(predicate) else { return .tree(.predicateReadsLiteralBinding) }
                    steps.append(.predicate(predicate, scope))
                    if predicate.authoredArmOffset != nil { canStartChoice = false }
                case .define(let definition, let rhs, let child):
                    let id = definition.binder
                    guard declared.insert(id).inserted else { return .tree(.bindingDefinedTwice) }
                    canStartChoice = false
                    if case .value = rhs.operation { literalBindings.insert(id) }
                    else if readsLiteralBinding(rhs) { literalBindings.insert(id) }
                    steps.append(.binding(definition, rhs, scope))
                    pending.append(.visit(child, scope + [id]))
                case .and(let left, let right):
                    pending.append(.visit(right, scope))
                    pending.append(.visit(left, scope))
                case .ifElse(let predicate, let yes, let no):
                    guard !readsLiteralBinding(predicate) else { return .tree(.predicateReadsLiteralBinding) }
                    steps.append(.condition(predicate, scope))
                    pending += [.end, .visit(no, scope), .otherwise(targets), .visit(yes, scope)]
                case .existsAction(let id, let domain, let child):
                    guard pending.isEmpty, canStartChoice else { return .tree(.choiceNotFirst) }
                    canStartChoice = false
                    steps.append(.choice(id, domain))
                    pending.append(.visit(child, scope + [id]))
                case .or: return .tree(.either)
                }
            }
        }
        return .straightLine(steps)
    }
}

extension SwiftEmitter {
    /// The code the generated machine runs for one step of `action`. The emitter and the execution report both read it.
    func stepPath(for action: CompiledAction) -> StepPath {
        switch StepShape.read(action.body, in: program.layout) {
        case .tree(let reason): return .tree(reason)
        case .straightLine(let steps):
            // `send` reaches an action through the public API. Converted storage is applied by a throwing function.
            // The one body reads the state's variables, not a snapshot; enabledness reads a whole snapshot.
            let sendable = model.api.actions.contains { $0.compiledAction == action.id } && !convertsAuthoredStorage
                && !steps.contains(where: \.readsEnabledness)
            if sendable, let write = CollectionWrite(steps, usesSwiftStorage: {
                   nativeSetIdentity(for: $0) == nil && nativeDictionaryIdentities(for: $0) == nil
               }) {
                return .inPlace(steps, write)
            }
            // A choice gives one outcome for each member of its domain. It stays on the successor visitor.
            let chooses = steps.contains { if case .choice = $0 { true } else { false } }
            return .straightLine(steps, commits: sendable && !chooses)
        }
    }

    /// `state` prefixes each state variable read; with an empty prefix a read names the local `variable(id)`.
    mutating func compactOperand(_ value: IRExpr, state: String = "state.") throws -> CompactOperand {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        return try CompactOperand(expression(value, state: state), fragments: fragments)
    }

    fileprivate mutating func compactTransition(
        _ steps: [CompactStep], action: ActionID, signature: String, name actionName: String, guards: NativeCheckingGuards?
    ) throws -> DeclSyntax {
        guard var method = try nativeDeclarations(signature + " {}").first?.as(FunctionDeclSyntax.self) else {
            throw unsupported("transition signature")
        }
        struct Choice {
            let domain: CompactOperand
            let element: String
            let binder: String
            let preparation: String
            let canThrow: Bool
        }
        let operands = NativeExpressionFragments()
        // Every operand reads the one snapshot `state`, the visitor's parameter.
        let projection = enterStateProjection()
        defer { leaveStateProjection() }
        var choice: Choice?
        var lines: [String] = []
        var mutable = false
        var canThrow = false
        var bindings: [(name: String, line: Int)] = []
        var read: Set<String> = []
        var observesWrites = false
        for step in steps {
            switch step {
            case .binding(_, let value, _), .write(_, let value, _):
                let operand = try compactOperand(value)
                let source = operands.insert(operand.syntax)
                read.formUnion(operand.tokens)
                canThrow = canThrow || operand.tokens.contains("try")
                if case .binding(let definition, _, _) = step {
                    let name = binder(definition.binder)
                    bindings.append((name, lines.count))
                    if definition.target != nil {
                        observesWrites = true
                        read.insert(name)
                    }
                    lines.append(try actionBindingSource(definition, action: action, source: source,
                        type: value.resultType, canThrow: operand.tokens.contains("try")))
                } else if case .write(let id, _, _) = step {
                    let slot = variable(id)
                    mutable = true
                    read.insert(slot)
                    lines.append("updates.\(slot) = \(source)")
                }
            case .predicate(let predicate, _), .condition(let predicate, _):
                let guardStep: Bool
                if case .predicate = step { guardStep = true } else { guardStep = false }
                if !guardStep || predicate.booleanConstant != true {
                    let operand = try compactOperand(predicate)
                    let source = operands.insert(operand.syntax)
                    read.formUnion(operand.tokens)
                    if guardStep { try guards?.record(predicate, source: operand.source, emitter: self) }
                    canThrow = canThrow || operand.tokens.contains("try")
                    if guardStep {
                        let rejection = guardRejection(predicate, returning: choice != nil ? "nil" : "[]")
                        lines.append("guard \(source) else { \(rejection) }")
                    } else {
                        lines.append("if \(source) {")
                    }
                }
                // The arm names the outcome's origin for a checking run.
                if guardStep, let offset = predicate.authoredArmOffset {
                    mutable = true
                    lines.append("updates = updates.entering(\(offset))")
                }
            case .otherwise:
                lines.append("} else {")
            case .end:
                lines.append("}")
            case .choice(let id, let domainExpression):
                guard let type = program.bindingTypes[id] else { throw unsupported("missing choice element type") }
                let fragments = NativeExpressionFragments()
                let members = fragments.insert(try compactOperand(domainExpression).syntax)
                let domain = try CompactOperand("SwiftTLA._nativeSorted(\(members), by: \(ordering(type)))", fragments: fragments)
                choice = Choice(domain: domain, element: try swiftType(type), binder: binder(id),
                    preparation: lines.joined(separator: "\n"), canThrow: canThrow || domain.tokens.contains("try"))
                lines = []
                canThrow = false
            }
        }
        // Superseded assignments still evaluate at their original sites and can fail.
        // Preserve the identity of a reached binding even when a later assignment supersedes it.
        for binding in bindings where !read.contains(binding.name) {
            lines[binding.line] += "\n_ = \(binding.name)"
        }
        if observesWrites { lines.insert(writeHistoryScopeSource, at: 0) }
        let evaluation = lines.joined(separator: "\n")
        func catching(_ evaluation: String, _ canThrow: Bool) -> String {
            canThrow ? """
            do {
                \(evaluation)
            } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
                return [failure]
            }
            """ : evaluation
        }
        let initialise = "\(mutable ? "var" : "let") updates = _Updates()"
        let projections = try stateProjectionDeclarations(projection).map { $0 + "\n" }.joined()
        let code: String
        if let choice {
            let prepare = choice.preparation + "\nchoices = " + operands.insert(choice.domain.syntax)
            code = """
            \(projections)let choices: [\(choice.element)]
            \(catching(prepare, choice.canThrow))
            return try SwiftTLA._nativeVisitCandidates(choices, emit: _emit) { \(choice.binder) in
                \(initialise)
                \(evaluation)
                return updates
            }
            """
        } else {
            code = """
            \(projections)\(initialise)
            \(catching(evaluation, canThrow))
            try _emit(updates)
            return []
            """
        }
        let source = """
        func transition() {
            // \(actionName)
            \(code)
        }
        """
        var parser = Parser(source, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        guard !file.hasError, let skeleton = file.statements.first?.item.as(FunctionDeclSyntax.self)?.body else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.action.straightLine", expected: "a valid straight-line transition",
                actual: "invalid generated Swift", nextSafeAction: "Report this native code generation failure.")
        }
        let body = operands.assemble(skeleton)
        guard !body.hasError else { throw unsupported("invalid generated action operand") }
        method.body = body
        return DeclSyntax(method)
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
