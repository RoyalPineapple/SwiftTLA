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

    private var hasReplies: Bool {
        model.surface.authoredStruct?.actions.values.contains(where: { $0.resultType != nil }) == true
    }

    private func returnsValue(_ name: String) -> Bool {
        model.surface.authoredStruct?.actions[name]?.resultType != nil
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
        let storage = try refinementStorage(hiddenVariables, parameters: appendedParameters, arguments: appendedArguments)
        let fields = try hiddenVariables.map {
            let type = $0.declaration.name == TransitionEffectCall.root
                ? "[SwiftTLA.TransitionEffectObservation]" : try swiftType(program.variableTypes[$0.id]!)
            return "let \(variable($0.id)): \(type)"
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
            public let state: State
            \(fields)\(storage.map { "\n" + $0.snapshot } ?? "")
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
        try verifyAuthoredRecordFields()
        var declarations = try machineBody()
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
        declarations += try sharedHelperDeclarations()
        return declarations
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
            guard model.effectsType != nil else { throw unsupported("requests of a system member without effects") }
            step = "(Self(execution: Snapshot(state: _execution.state\(noRequests))\(configured)), "
                + "Self._effectObservations(in: _execution))"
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
        // A model holding this one as `@Linked` sends it an action through `$member.send(_:)`, which names the action
        // the way a wire's delivery does.
        let formalCall = model.supportsPublicActions ? """
            @_documentation(visibility: internal)
            public static func _systemFormalCall(for action: Action) throws -> SwiftTLA.FormalActionCall {
                try _formalCall(for: action)
            }
            """ : ""
        return try nativeDeclarations("""
        public typealias SystemModel = \(model.typeName)
        public typealias SystemEffects = \(effects)
        \(formalCall)
        \(try systemActionsSource())
        @_documentation(visibility: internal)
        public func _systemStep() throws -> (member: Self, requests: [SwiftTLA.TransitionEffectObservation]) {
            \(step)
        }
        \(inside)
        @_documentation(visibility: internal)
        public func _systemModel() throws -> \(model.typeName) {
            try Self._authoredModel(_execution\(configured))
        }
        @_documentation(visibility: internal)
        public func _systemStored(_ _model: \(model.typeName)) throws -> Self {
            Self(execution: Snapshot(state: State(\(fields))\(noRequests))\(configured))
        }
        @_documentation(visibility: internal)
        public static func _systemRequesting(_ _model: \(model.typeName), as _requester: SwiftTLA.TLAValue.IntegerLiteralType) -> \(model.typeName) {
            \(marking)return _model
        }
        """)
    }

    /// The model's actions, as a model holding it names them (`SystemMemberMachine.SystemActions`): a `SystemAction`
    /// for each action without arguments, and for each action with arguments a call type with the action's own labels
    /// and types, which a model holding the model lifts into its own `Action`.
    private func systemActionsSource() throws -> String {
        var entries: [String] = [], names: [String] = [], calls: [String] = []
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
            var parameters: [String] = [], arguments: [String] = []
            for (position, binding) in bindings.enumerated() {
                let type = try swiftType(program.bindingTypes[binding.binder]!)
                parameters.append("\(binding.swiftIdentifier) _a\(position): \(type)")
                arguments.append("\(binding.argumentPrefix)_a\(position)")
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

    private mutating func machineBody() throws -> [DeclSyntax] {
        let configurationParameters = machineParameters
        let configurationArguments = machineArguments
        let appendedParameters = configurationParameters.isEmpty ? "" : ", \(configurationParameters)"
        let appendedArguments = configurationArguments.isEmpty ? "" : ", \(configurationArguments)"
        var declarations = try machineStateDeclarations(configurationParameters: configurationParameters,
            configurationArguments: configurationArguments)
        declarations += try formalProjectionDeclarations()
        declarations += try actionDeclarations()
        let sites = model.surface.actionLocations.sorted { $0.key < $1.key }
        if !sites.isEmpty {
            let entries = sites.map { "\(String(reflecting: $0.key)): \($0.value)" }.joined(separator: ",\n")
            declarations += try nativeDeclarations("""
            public static var _actionLocations: [SwiftTLA.TLAValue.StringLiteralType: SwiftTLA.AuthoredBranchLocation] {
                [\(entries)]
            }
            """)
        }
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
        try appendPublicActionMembers(to: &declarations, parameters: appendedParameters, arguments: appendedArguments)
        declarations += try propertyDeclarations(configurationParameters: appendedParameters)
        declarations += try refinementDeclarations()
        return declarations
    }

    private mutating func appendPublicActionMembers(
        to declarations: inout [DeclSyntax], parameters appendedParameters: String, arguments appendedArguments: String
    ) throws {
        let api = model.api
        for apiAction in api.actions {
            declarations.append(try successorFunction(program[apiAction.compiledAction], configurationParameters: appendedParameters,
                configurationArguments: appendedArguments))
        }
        if let build = try authoredModelFunction(configurationParameters: appendedParameters) { declarations += try nativeDeclarations(build) }
        if let control = try authoredProcessDeclarations() { declarations += try nativeDeclarations(control) }
        declarations += try dispatchDeclarations(configurationArguments: appendedArguments)
        if !api.actions.isEmpty {
            declarations.append(DeclSyntax(stringLiteral: """
            /// Takes `action` as one step and nothing more: the step a check takes and a trace records. An
            /// application sends an input with `send(_:)`, which takes the inside steps after it too.
            public mutating func step(_ action: Action) throws {
                try _applySelected(action)
            }
            """))
            declarations += try runToCompletionDeclarations()
            if model.namespace { declarations += try liveMachineDeclarations() }
            // A machine outside a model's namespace keeps a one-step `send`: no application runs it.
            if !model.namespace {
                declarations.append("public mutating func send(_ action: Action) throws { try step(action) }")
            }
        } else if model.namespace {
            // A handler-only parent still exposes its output type to the enclosing system,
            // including Never when it only consumes replies.
            declarations += try outputDeclarations()
        }
        if let effects = model.effectsType {
            guard let slot = program.layout.variables.first(where: { $0.declaration.name == TransitionEffectCall.root }) else {
                throw unsupported("missing transition effect observation")
            }
            declarations += try nativeDeclarations("""
            public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [SwiftTLA.TLAValue.StringLiteralType] {
                try snapshot.\(variable(slot.id)).map(\(effects).describe)
            }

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
        let effects = model.effectsType
        let requests = effects == nil ? "[]" : "Self._effectObservations(in: next._execution)"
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
        return try outputDeclarations() + nativeDeclarations("""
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

    private mutating func initialStateSource(fragments: NativeExpressionFragments) throws -> (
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
                if program.layout.variables[initialization.variable.ordinal].declaration.name == TransitionEffectCall.root {
                    code += "let \(name): [SwiftTLA.TransitionEffectObservation] = []\n"
                } else {
                    code += "let \(name): \(try swiftType(type)) = \(try self.expression(expression, state: ""))\n"
                }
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
                    (name: variable($0.variable), type: program.layout.variables[$0.variable.ordinal].declaration.name == TransitionEffectCall.root
                        ? "[SwiftTLA.TransitionEffectObservation]" : try swiftType(program.variableTypes[$0.variable]!))
                }
                scopes.append(.branch(
                    prefix: code, variable: name, candidates: candidates,
                    ordinal: initialization.variable.ordinal, bound: bound))
                code = ""
            }
        }
        code += "SwiftTLA._appendNativeOutcome(&result, \(executionState(values: variable)))\n"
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
        let source = try initialStateSource(fragments: fragments)
        let hasRandomSubset = hasRandomSubsetInitializer
        let appendedParameters = parameters.isEmpty ? "" : ", " + parameters
        let appendedArguments = arguments.isEmpty ? "" : ", " + arguments
        let samplingParameter = hasRandomSubset ? ", _sampleRandomSubset: \(nativeBoolType) = false" : ""
        let unselectedArguments = "_selectedInitial: nil as State?\(hasRandomSubset ? ", _sampleRandomSubset: false" : "")\(appendedArguments)"
        let body = try initialBody(source.code, scopes: source.scopes, fragments: fragments)
        // A model with no state of its own (only members) never sets these: `let` keeps the client's build quiet.
        let tracking = program.behavior.initializations.isEmpty ? "let" : "var"
        let prefix = Parser.parse(source: """
        var result: [Snapshot] = []
        var failures: [SwiftTLA.InitialEvaluationFailure] = []
        \(tracking) evaluatingInitializerOrdinal: \(nativeIntType)?\(tracking == "let" ? " = nil" : "")
        \(tracking) evaluatingInitialBindings: @Sendable () throws -> SwiftTLA.TLAStateProjection = { try SwiftTLA._nativeFormalProjection([]) }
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
    /// the values of the parameter's type for a Bool or finite enum parameter written without one.
    func authoredDomain(_ binding: CompiledActionBinding, of action: CompiledAction, loaded: String) throws -> AuthoredDomain {
        guard let authored = model.surface.authoredStruct, let name = authoredMethod(of: action.id)?.name,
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
            // An inferred finite enum domain is a formal set. Render its members in the same canonical
            // order _authoredDomain uses at runtime, independently of Swift's randomized Set iteration.
            members = values.sorted()
        } else {
            throw unsupported("a parameter of '\(name)' with neither `@In` nor a finite type")
        }
        let element = program.bindingTypes[binding.binder]!
        let values = "SwiftTLA._authoredDomain([\(try members.map { try literal($0, as: element) }.joined(separator: ", "))]"
            + " as [\(try swiftType(element))])"
        return AuthoredDomain(values: values, membership: { "\(values).contains(\($0))" }, readsModel: false)
    }

    mutating func enabledDeclarations(configurationParameters: String, configurationArguments: String) throws -> [DeclSyntax] {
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
            // The author's struct holds the state; each `@In` domain is the author's expression evaluated on it.
            let authored = try action.bindings.map { try authoredDomain($0, of: action, loaded: "_model") }
            let projectsModel = authored.contains(where: \.readsModel)
            let projections = projectsModel
                ? ["let _model = try Self._authoredModel(state\(configurationArguments))"] : []
            if unary {
                let name = binder(action.bindings[0].binder)
                selectedMembership = (name, authored[0].membership(name))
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
            let visit = "_visitSuccessors\(action.id.ordinal)(from: state\(extra)\(configurationArguments), model: _loaded, checking: &context)"
            let step = """
                var enabled = false
                let failures = try \(visit) { _ in enabled = true }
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

    /// The author's struct holding one state of one configuration: its stored properties and, in a process model, where
    /// the process stands. A step and a claim both start from it, so `position` reads the same in both. It is built with
    /// the loading initializer the model's extension declares, which runs nothing of the author's `init`.
    mutating func authoredModelFunction(configurationParameters: String) throws -> String? {
        guard let authored = model.surface.authoredStruct else { return nil }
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
        let body: String
        if let slot = program.layout.variables.first(where: { $0.declaration.name == TransitionEffectCall.root }) {
            body = "var model = \(load)\nmodel._swiftTLAArriving = state.\(variable(slot.id))\nreturn model"
        } else {
            body = "return \(load)"
        }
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
    /// caller loaded from the state. Nil when the reader did not record the claim.
    func authoredClaimValue(property: String?, enabledActions: Set<ActionID>, configurationArguments: String) -> String? {
        authoredClaimRead(properties: property.map { [$0] } ?? []).map {
            authoredModelValue($0, enabledActions: enabledActions, configurationArguments: configurationArguments)
        }
    }

    /// A predicate the author writes as several properties, `@Constraint` or `@Assumption`: the conjunction of the
    /// properties in source order, as the compiled predicate conjoins its clauses. Nil when the clauses of the compiled
    /// predicate are not the recorded properties one for one.
    func authoredClaimBody(properties: [String], of query: CompiledStateQuery, configurationArguments: String) -> String? {
        guard properties.count == query.clauseSourceOffsets.count else { return nil }
        return authoredClaimRead(properties: properties).map {
            authoredModelRead($0, enabledActions: query.enabledActions, configurationArguments: configurationArguments)
        }
    }

    /// The conjunction of the author's `properties` on `_model`.
    private func authoredClaimRead(properties: [String]) -> String? {
        guard !properties.isEmpty else { return nil }
        return properties.map { "_model.`\($0)`" }.joined(separator: " && ")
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
        guard !methods.isEmpty, methods.count == query.clauseSourceOffsets.count else { return nil }
        return """
        let _model = try Self._authoredModel(state\(configurationArguments))
        let _next = try Self._authoredModel(nextState\(configurationArguments))
        return \(methods.map { "_model.`\($0)`(next: _next)" }.joined(separator: " && "))
        """
    }

    /// The author's `Position` for each location the process can stand at: a step or `.finished`.
    func authoredProcessDeclarations() throws -> String? {
        guard let process = model.surface.authoredStruct?.process else { return nil }
        let done = program.layout.controlLocations.first { $0.sourceName == CompilerControlSymbol.done.rawValue }
        var positions = try process.turns.map { turn in
            (try location(ofAction: turn.action), ".`\(turn.name)`")
        }
        if let done { positions.append((done.id, ".finished")) }
        var arms = positions.map { "case .location\($0.0.ordinal): return \($0.1)" }
        if Set(positions.map(\.0)).count < program.layout.controlLocations.count {
            arms.append(#"default: Swift.preconditionFailure("The process stands at a location that is no step of its function.")"#)
        }
        return """
        private static func _authoredPosition(_ location: _ControlLocation) -> \(model.surface.typeName).Position {
            switch location {
            \(arms.joined(separator: "\n"))
            }
        }
        """
    }

    /// A destination that ProcessFlow resolved for a turn result, in the same control-location layout as the formal step.
    func processDestination(_ action: String?) throws -> String {
        let location: ControlLocationID
        if let action {
            location = try self.location(ofAction: action)
        } else {
            guard let done = program.layout.controlLocations.first(where: { $0.sourceName == CompilerControlSymbol.done.rawValue }) else {
                throw unsupported("a process return without a finished position")
            }
            location = done.id
        }
        return "_ControlLocation.location\(location.ordinal)"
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
        guard let authored = model.surface.authoredStruct,
              let api = model.api.actions.first(where: { $0.compiledAction == action }) else { return nil }
        // A step inside a procedure takes what its procedure was passed, which the turn alone fixes. No binding carries it.
        if let turn = procedureTurn(of: action) { return (turn.turn.name, turn.turn.labels) }
        // A process's `Terminating` step is the stutter after it finished, which the expansion writes as a method.
        if program[action].isTermination, authored.process != nil { return ("_swiftTLATerminating", []) }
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
        let effects = program.layout.variables.first { $0.declaration.name == TransitionEffectCall.root }
        if let effects { kept[effects.id] = "_effects" }
        // A turn runs only where its process stands at it. Its result selects the continuation that ProcessFlow resolved
        // from the author's process body, which the formal step uses too.
        var entry = "", destination = "", call = "try SwiftTLA._authoredStep($0.`\(name)`(\(arguments)))"
        let reply = returnsValue(name)
        if reply {
            entry = "var _reply: SwiftTLA.TransitionEffectObservation?"
            call = "_reply = try SwiftTLA._linkedResult($0.`\(name)`(\(arguments)), operation: \(String(reflecting: name)))"
        }
        if let counter = program.layout.variables.first(where: { $0.declaration.origin == .programCounter }),
           let process = model.surface.authoredStruct?.process {
            let slot = "state." + variable(counter.id)
            if let index = process.turns.firstIndex(where: { $0.name == name }) {
                let here = "_ControlLocation.location\(try location(ofAction: process.turns[index].action).ordinal)"
                let key = try processKey(of: action, counter: counter.id)
                let standing = key.map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(slot)))" } ?? slot
                entry = "guard SwiftTLA._nativeEqual(\(standing), \(here)) else { return [] }"
                guard let paths = process.destinations[process.turns[index].action] else {
                    throw unsupported("a process turn without resolved continuations")
                }
                let next: String
                switch process.turns[index].result {
                case .unit:
                    next = try processDestination(paths.completed)
                case .boolean:
                    entry += "\nvar _turn: SwiftTLA.TLAValue.BooleanLiteralType = false"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "_turn ? \(try processDestination(paths.onTrue)) : \(try processDestination(paths.onFalse))"
                case .progressUnit:
                    entry += "\nvar _turn = SwiftTLA.Progress<Void>.pending"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "{ () -> _ControlLocation in if case .pending = _turn { return \(here) }; "
                        + "return \(try processDestination(paths.completed)) }()"
                case .progressBoolean:
                    entry += "\nvar _turn = SwiftTLA.Progress<SwiftTLA.TLAValue.BooleanLiteralType>.pending"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "{ () -> _ControlLocation in guard case .completed(let _value) = _turn else { return \(here) }; "
                        + "return _value ? \(try processDestination(paths.onTrue)) : \(try processDestination(paths.onFalse)) }()"
                case .value:
                    // The value waits in the state for the next turn.
                    call = "_ = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = try processDestination(paths.completed)
                case .optionalValue:
                    entry += "\nvar _turn = false"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments))) != nil"
                    next = "_turn ? \(try processDestination(paths.onTrue)) : \(try processDestination(paths.onFalse))"
                case .optionalBoolean:
                    entry += "\nvar _turn: SwiftTLA.TLAValue.BooleanLiteralType? = nil"
                    call = "_turn = try SwiftTLA._authoredResult($0.`\(name)`(\(arguments)))"
                    next = "{ () -> _ControlLocation in guard let _value = _turn else { "
                        + "return \(try processDestination(paths.onNil)) }; "
                        + "return _value ? \(try processDestination(paths.onTrue)) : \(try processDestination(paths.onFalse)) }()"
                case .progressValue:
                    entry += "\nvar _turn = false"
                    call = "_turn = try SwiftTLA._completed($0.`\(name)`(\(arguments)))"
                    next = "_turn ? \(try processDestination(paths.completed)) : \(here)"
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
        let key = reply ? "SwiftTLA._LinkedCandidate(snapshot: candidate, reply: _reply)" : "candidate"
        let keyType = reply ? "SwiftTLA._LinkedCandidate<Snapshot>" : "Snapshot"
        let visited = reply ? "candidate, _reply" : "candidate"
        let visitor = effects == nil ? ") { _next in" : ", effects: { _next, _effects in"
        // A method that asks `isEnabled(.action(...))` gets the machine's answer for the state the step starts from.
        let asks = program.behavior.enabledActionDependencies[action.id]?.isEmpty == false
        let opening = asks ? ["try SwiftTLA._withAuthoredEnabledness({ (_action: Action) in "
            + "try Self(execution: state\(configurationArguments)).isEnabled(_action) }) {"] : []
        return """
        \(entry)
        let _model = try _loaded.get()
        \(takes.joined(separator: "\n"))
        var emitted = SwiftTLA._nativeCandidateSet(\(keyType).self)
        var yields = SwiftTLA._nativeBranchYieldBuffer(context)
        defer { SwiftTLA._nativePublishBranchYields(&context, yields) }
        \(opening.joined(separator: "\n"))
        try SwiftTLA._forEachAuthoredSuccessor(of: _model, { \(call) }\(visitor)
            \(destination)
            let candidate = \(successor)
            let retained = SwiftTLA._nativeInsertCandidate(&emitted, \(key))
            SwiftTLA._nativeAppendBranchYield(&yields, arm: nil, retained: retained)
            if retained { try visit(\(visited)) }
        }\(effects == nil ? "" : ")")
        \(opening.map { _ in "}" }.joined(separator: "\n"))
        return []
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
        let reply = authoredMethod(of: action.id).map { returnsValue($0.name) } == true ? ", SwiftTLA.TransitionEffectObservation?" : ""
        let start = "from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters), model _loaded: \(loadedModelType)"
        return DeclSyntax(stringLiteral: """
        private static func _visitSuccessors\(action.id.ordinal)(\(start),
                                                      checking context: inout CheckingContext<CheckingRegisters>?,
                                                      _ visit: (Snapshot\(reply)) throws -> Void) throws -> [NativeMachineEvaluationError] {
            \(body)
        }
        """)
    }

    mutating func dispatchDeclarations(configurationArguments: String) throws -> [DeclSyntax] {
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
        var visitorCases: [String] = []
        var replyCases: [String] = []
        var formalCases: [String] = []
        var candidateEnumeration: [String] = []
        // Whether a candidate loop reads an `@In` domain from the author's struct.
        var candidatesLoadModel = false
        for api in model.api.actions {
            let action = program[api.compiledAction]
            var pattern: [String] = []
            var invocation: [String] = []
            var visitorValidations: [String] = []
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
                    let authored = try authoredDomain(binding, of: action, loaded: "_model")
                    loadsModel = loadsModel || authored.readsModel
                    visitorValidations.append("guard \(authored.membership(name)) else { return [] }")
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
            if loadsModel {
                // The visitor takes the struct its caller loaded once for the state.
                visitorValidations.insert("let _model = try _loaded.get()", at: 0)
                candidatesLoadModel = true
            }
            let label = ".\(api.swiftIdentifier)" + (pattern.isEmpty ? "" : "(\(pattern.joined(separator: ", ")))")
            let formalName = action.renderedName
            formalCases.append("case \(label): return FormalActionCall(name: \(String(reflecting: formalName)), arguments: [\(formalArguments.joined(separator: ", "))])")
            let visitorArguments = invocation.isEmpty ? "" : ", " + invocation.joined(separator: ", ")
            let visitorStart = "_execution\(visitorArguments)\(configurationArguments), model: _loaded"
            let returns = authoredMethod(of: action.id).map { returnsValue($0.name) } == true
            let visit = hasReplies && !returns ? "{ try visit($0, nil) }" : "visit"
            if returns { replyCases.append("if case .\(api.swiftIdentifier) = action { return true }") }
            visitorCases.append("""
            case \(label):
                \(visitorValidations.joined(separator: "\n"))
                return try Self._visitSuccessors\(action.id.ordinal)(from: \(visitorStart), checking: &context, \(visit))
            """)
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
            SwiftTLA._authoredLoad { try Self._authoredModel(_execution\(configurationArguments)) }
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
        let bridge = hasReplies ? """
            try _visitOutcomes(for: action, \(walkedModel)checking: &context) { snapshot, _ in try visit(snapshot) }
        }
        public static var _hasReplies: Bool { true }
        public static func _hasReply(_ action: Action) -> Bool {
            \(replyCases.joined(separator: "\n"))
            return false
        }
        public func _systemSteps(for action: Action) throws
            -> [(member: Self, requests: [SwiftTLA.TransitionEffectObservation])] {
            var results: [(Self, [SwiftTLA.TransitionEffectObservation])] = []
            var context: CheckingContext<CheckingRegisters>? = CheckingContext(registers: try initialCheckingRegisters())
            let failures = try _visitOutcomes(for: action, \(freshModel)checking: &context) { snapshot, reply in
                let step = try Self(execution: snapshot\(configurationArguments))._systemStep()
                results.append((step.member, step.requests + (reply.map { [$0] } ?? [])))
            }
            if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            return results
        }
        private func _visitOutcomes(for action: Action, \(routedModel)checking context: inout CheckingContext<CheckingRegisters>?,
                                    _ visit: (Snapshot, SwiftTLA.TransitionEffectObservation?) throws -> Void) throws -> [NativeMachineEvaluationError] {
        """ : ""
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
            \(bridge.isEmpty ? "" : bridge + "\n            ")switch action {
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
        if let process = model.surface.authoredStruct?.process {
            declarations += try fragments.declarations("public static var hasProcess: \(nativeBoolType) { true }")
            let counter = program.layout.variables.first { $0.declaration.origin == .programCounter }
            let done = program.layout.controlLocations.first { $0.sourceName == CompilerControlSymbol.done.rawValue }
            let unfinished: String
            if let counter, let done {
                let slot = "_execution." + variable(counter.id)
                let finished = "_ControlLocation.location\(done.id.ordinal)"
                unfinished = process.hasParameter ? "\(slot).values.contains { $0 != \(finished) }" : "\(slot) != \(finished)"
            } else if let counter, process.hasParameter {
                unfinished = "!_execution.\(variable(counter.id)).isEmpty"
            } else {
                unfinished = "true"
            }
            declarations += try fragments.declarations("""
                @_documentation(visibility: internal)
                public var _hasUnfinishedProcess: \(nativeBoolType) { \(unfinished) }
                """)
        }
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
            // A model that steps through its methods checks the author's own property, on the struct its caller loaded.
            // A claim the reader did not record keeps the generated evaluation, which reads the level from `level`.
            if let value = authoredClaimValue(property: model.surface.authoredStruct?.invariants[invariant.name],
                enabledActions: invariant.predicate.enabledActions, configurationArguments: arguments) {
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
            // The machine checks the author's own property.
            let (declaration, check) = try authoredTemporalProperty(property,
                configurationParameters: configurationParameters, arguments: arguments)
            declarations += try fragments.declarations(declaration)
            temporalProperties.append(check)
        }
        let unsupportedRefinements = program.refinements.map {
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
