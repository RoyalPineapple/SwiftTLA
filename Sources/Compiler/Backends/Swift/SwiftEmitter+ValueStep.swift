import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import enum SwiftTLAGateCore.Gate

/// Only the machine bridge needs compiled action cases. Value calls on a checked
/// receiver use the same Swift dispatch, including isolation of refused writes.
private struct ValueStep {
    var requests: [String] = []
    private var operations: [(method: String, input: String)] = []
    private var replies: [String] = []
    private var bodies: [String] = []

    static func payload(_ parts: [String]) -> String {
        parts.isEmpty ? "" : "(" + parts.joined(separator: ", ") + ")"
    }

    mutating func append(
        _ name: String, method: String, labels: [String?], result: String?,
        isolated: Bool, chooses: Bool, admission: String
    ) -> String {
        let values = labels.indices.map { "_v\($0)" }
        operations.append((Name.unescaped(method), name))
        let pattern = ".\(name)" + Self.payload(values.map { "let " + $0 })
        let arguments = zip(labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
        let hasReply = result != nil
        let target = isolated ? "_candidate" : "self"
        let call = "\(target).`\(method)`(\(SwiftEmitter.attemptArguments(arguments)))"
        var invoke = hasReply ? "try SwiftTLA._authoredResult(\(call))" : "try SwiftTLA._authoredStep(\(call))"
        if isolated {
            let body = hasReply ? "let _reply = \(invoke)" : invoke
            let result = hasReply ? "\nreturn _reply" : ""
            invoke = """
                try SwiftTLA._pickInPlace(choices: _choices\(admission)) { _choices in
                    var _candidate = self
                    \(body)
                    self = _candidate\(result)
                }
                """
        } else if chooses {
            invoke = "try SwiftTLA._pickInPlace(choices: _choices\(admission)) { _choices in \(invoke) }"
        }
        if let result {
            replies.append("case \(name)(\(result))")
            bodies.append("case \(pattern): return .\(name)(\(invoke))")
        } else {
            replies.append("case \(name)")
            bodies.append("case \(pattern):\n\(invoke)\nreturn .\(name)")
        }
        return pattern
    }

    var requestType: String {
        """
        public enum StepInput: Sendable {
            \(requests.joined(separator: "\n"))
        }
        """
    }

    func dispatch(access: String = "") -> String {
        // Match LinkedDelivery.Admission's canonical order even when the
        // generated Action cases have a different declaration order.
        let tags = operations.sorted { $0.method < $1.method }.enumerated().map { index, operation in
            "case .\(operation.input): return \(index)"
        }
        return """
        @_documentation(visibility: internal)
        public static func _deliveryOperation(_ input: StepInput) -> \(nativeIntType) {
            switch input {
            \(tags.joined(separator: "\n"))
            }
        }

        public enum StepReply: Sendable {
            \(replies.joined(separator: "\n"))
        }

        @discardableResult
        public mutating func step(_ input: StepInput, _swiftTLAChoices: SwiftTLA.ChoiceScript?,
                                  _swiftTLAAssertions: SwiftTLA._AuthoredAssertions?) throws(SwiftTLA.Refusal) -> StepReply {
            try SwiftTLA._refusing { try _performStep(input, choices: _swiftTLAChoices, assertions: _swiftTLAAssertions) }
        }

        // Internal checking callers must see errors other than a modeled refusal.
        \(access)mutating func _performStep(_ input: StepInput, choices _choices: SwiftTLA.ChoiceScript?,
                                           assertions _assertions: SwiftTLA._AuthoredAssertions?) throws -> StepReply {
            switch input {
            \(bodies.joined(separator: "\n"))
            }
        }
        """
    }
}

extension SwiftEmitter {
    // Processes can run in a model that accepts no calls. An uninhabited
    // argument keeps those turns out of the public interface.
    static let noInputStep = """
        public enum StepInput: Sendable {}
        public enum StepReply: Sendable {}
        @_documentation(visibility: internal)
        public static func _deliveryOperation(_ input: StepInput) -> \(nativeIntType) {}
        public mutating func step(_ input: StepInput, _swiftTLAChoices: SwiftTLA.ChoiceScript?,
                                  _swiftTLAAssertions: SwiftTLA._AuthoredAssertions?) throws(SwiftTLA.Refusal) -> StepReply {}
        """

    private static let responseSignature = """
        public static func _stepResponse(_ reply: StepReply, matching requested: \(nativeStringType)?, recording: \(nativeBoolType))
            throws -> SwiftTLA.TransitionEffectObservation?
        """

    /// A process-only receiver has a roster but no deliverable action.
    /// Keep the conversion total in the uninhabited directions.
    static func noInputReceiver(action: String, hasCases: Bool = true) -> String {
        noInputStep + "\n" + """
        @_documentation(visibility: internal)
        public static func _deliveryInput(_ action: \(action)) throws -> StepInput {
            \(hasCases ? "throw SwiftTLA.ModelCompositionError.unsupportedInput(Self.self, action)" : "")
        }
        @_documentation(visibility: internal)
        public static func _deliveryAction(_ input: StepInput) throws -> \(action) {}
        @_documentation(visibility: internal)
        \(Self.responseSignature) {}
        """
    }

    var usesActionAsStepInput: Bool {
        guard !model.inputActions.isEmpty, model.inputActions.count == model.api.actions.count else { return false }
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        return model.surface.actionCases.values.allSatisfy { modeled.contains($0.identifier) }
    }

    /// The input, its matching result, and the one dispatch on the authored value.
    /// The machine's action enum can also name process turns, so only its actual
    /// inputs cross the bridge. An action's identity survives even for equal result types.
    func valueStepMembers(holder: WiredSystemSyntax.System? = nil) throws -> [DeclSyntax] {
        let inputs = model.inputActions
        guard !inputs.isEmpty else {
            let hasCases = holder != nil || !model.api.actions.isEmpty || !model.surface.actionCases.isEmpty
            return try nativeDeclarations(Self.noInputReceiver(
                action: holder == nil ? model.inputActionType : "_SwiftTLASystem.Action", hasCases: hasCases))
        }
        let allInputs = usesActionAsStepInput
        var steps = ValueStep()
        var lifts: [String] = [], actions: [String] = [], answers: [String] = []
        for (api, method) in inputs {
            let bindings = api.bindings.filter(\.isPublic)
            let name = api.swiftIdentifier
            let authored = model.surface.authoredStruct
            let reaches = model.surface.memberActions.contains(method.name)
            let chooses = authored?.choosingInputs.contains(method.name) == true
            // A declaration can lack the full refusal proof when it references another file.
            // Keep each attempt private until the method has returned.
            let isolated = authored?.inPlaceSteps.contains(method.name) != true
                && (reaches || authored?.pickingSteps.contains(method.name) != true)
            // One script covers the receiver and its synchronous output handlers.
            // Live wires can carry choices beyond the owned operation summary.
            let admission = reaches && !chooses && holder?.holdsOnlyOwned == true ? ", when: Self._inputCanChoose" : ""
            let pattern = steps.append(name, method: method.name, labels: method.labels,
                result: returnsValue(method.name) ? "_LinkedResult_\(method.name)" : nil,
                isolated: isolated, chooses: reaches || chooses, admission: admission)
            if holder != nil || !allInputs {
                let arguments = bindings.enumerated().map { $1.argumentPrefix + "_v\($0)" }
                let own = ".\(name)\(ValueStep.payload(arguments))"
                let action = holder == nil ? own : "._input(\(own))"
                actions.append("case \(pattern): return \(action)")
            }
            if !allInputs {
                let fields = try bindings.map { binding in
                    "\(binding.declarationPrefix)\(try swiftType(bindingType(binding.binder)))"
                }
                let carried = bindings.enumerated().map { $1.argumentPrefix + "_v\($0)" }
                steps.requests.append("case \(name)\(ValueStep.payload(fields))")
                lifts.append("case \(pattern): return .\(name)\(ValueStep.payload(carried))")
            }
            if returnsValue(method.name) {
                answers.append("""
                    case .\(name)(let _value):
                    let operation = Self._LinkedOperation_\(method.name)
                    if let requested, requested != operation {
                        throw SwiftTLA.ModelCompositionError.wrongReply(expected: requested, actual: operation)
                    }
                    return recording ? try SwiftTLA._linkedResult(_value, operation: operation) : nil
                    """)
            }
        }
        let request = allInputs ? "public typealias StepInput = \(model.inputActionType)" : steps.requestType
        let bridge = allInputs ? "_action" : """
            switch _action {
            \(lifts.joined(separator: "\n"))
            default: return nil
            }
            """
        var members = try nativeDeclarations("""
            \(request)
            fileprivate static func _stepInput(_ _action: \(model.inputActionType)) -> StepInput? {
                \(bridge)
            }

            \(steps.dispatch())
            """)
        if holder != nil || !allInputs {
            let action = holder == nil ? model.inputActionType : "_SwiftTLASystem.Action"
            let unwrap = holder == nil ? "let own = action" :
                "guard let own = _SwiftTLASystem._ownAction(action) else { throw SwiftTLA.ModelCompositionError.unsupportedInput(Self.self, action) }"
            members += try nativeDeclarations("""
                @_documentation(visibility: internal)
                public static func _deliveryInput(_ action: \(action)) throws -> StepInput {
                    \(unwrap)
                    guard let input = Self._stepInput(own) else { throw SwiftTLA.ModelCompositionError.unsupportedInput(Self.self, action) }
                    return input
                }
                @_documentation(visibility: internal)
                public static func _deliveryAction(_ input: StepInput) throws -> \(action) {
                    switch input {
                    \(actions.joined(separator: "\n"))
                    }
                }
                """)
        }
        let body: String
        let noReply = """
            if let requested { throw SwiftTLA.ModelCompositionError.wrongReply(expected: requested, actual: nil) }
            return nil
            """
        if answers.isEmpty {
            body = noReply
        } else {
            if answers.count < inputs.count { answers.append("default: " + noReply) }
            body = "switch reply {\n" + answers.joined(separator: "\n") + "\n}"
        }
        members += try nativeDeclarations("""
            @_documentation(visibility: internal)
            \(Self.responseSignature) {
                \(body)
            }
            """)
        return members
    }
}

extension SwiftBackend {
    /// Swift checks the typed calls in the module that defines the value.
    /// No settings, operation bodies, input domains or machine facts are read here.
    package static func templateValueStep(in model: StructDeclSyntax, header: Gate.ModelHeader) throws -> [DeclSyntax] {
        let inputs = model.memberBlock.members.compactMap { item -> (FunctionDeclSyntax, Gate.ActionHeader)? in
            guard let method = item.decl.as(FunctionDeclSyntax.self),
                  let action = header.action(of: method, in: model) else { return nil }
            return (method, action)
        }
        guard !inputs.isEmpty else { return try nativeDeclarations(SwiftEmitter.noInputStep) }

        var steps = ValueStep()
        for (method, action) in inputs {
            let name = method.name.trimmedDescription
            let fields = action.parameters.map { "\($0.label): \($0.type.trimmedDescription)" }
            steps.requests.append("case \(name)\(ValueStep.payload(fields))")
            // Only a bound owner knows which operations are safe in place.
            // A refused call must leave the entire value at its entry state.
            _ = steps.append(name, method: action.name.unescapedSwift, labels: action.parameters.map(\.callLabel),
                result: action.result?.trimmedDescription, isolated: true, chooses: false,
                admission: "")
        }
        return try nativeDeclarations(steps.requestType + "\n" + steps.dispatch(access: "@_spi(SwiftTLABinding) public "))
    }

    /// Validate the ingress bridge against the checked specialization. Both the
    /// machine and Swift callers use the dispatch defined with the actions.
    static func validateBoundInputs(_ binding: Gate.Result.Binding) throws {
        let owner = binding.owner
        let methods = binding.actionMethods
        guard let model = owner.model, let inputs = owner.authoredInputs,
              let header = owner.header, header.modelParameters + header.valueParameters == binding.parameters,
              inputs.count == methods.count else {
            throw SourceParseDiagnostic(message: "Resolve all input domains before binding this holder.", source: binding.declaration)
        }
        let helpers = SwiftTLACheckedModel.Model.helperQueries(model.helpers)
        let queries = SwiftTLACheckedModel.Model.actionQueries(inputs, queries: helpers)
        for (index, input) in inputs.enumerated() {
            let (method, action) = methods[index]
            guard input.name.unescapedSwift == action.name.unescapedSwift,
                  input.parameters.count == action.parameters.count else {
                throw SourceParseDiagnostic(message: "The checked input does not match this method.", source: method.name)
            }
            guard method.modifiers.contains(where: { $0.name.text == "public" }) else {
                throw SourceParseDiagnostic(message: "Make this imported input public for the bound model's step.",
                    source: method.name)
            }
            guard queries[index].isEmpty else {
                throw SourceParseDiagnostic(message: "This bound input needs an enabledness probe on the holder's machine.",
                    source: method.name)
            }
        }
    }
}
