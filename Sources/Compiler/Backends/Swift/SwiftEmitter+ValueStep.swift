import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import enum SwiftTLAGateCore.Gate

/// Only the machine bridge needs compiled action cases. Value calls on a checked
/// receiver use the same Swift dispatch, including isolation of refused writes.
private struct ValueStep {
    var requests: [String] = []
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

    func requestType(owner: String? = nil, lifts: [String] = []) -> String {
        // A composed action hashes its actual input with the owner's formal identity.
        let identity = owner.map { type in
            """
            fileprivate var _ownerAction: \(type) {
                switch self {
                \(lifts.joined(separator: "\n"))
                }
            }
            public static func == (lhs: Self, rhs: Self) -> Swift.Bool { lhs._ownerAction == rhs._ownerAction }
            public func hash(into hasher: inout Swift.Hasher) { hasher.combine(_ownerAction) }
            """
        } ?? ""
        return """
        public enum StepInput: \(owner == nil ? "" : "Swift.Hashable, ")Sendable {
            \(requests.joined(separator: "\n"))
            \(identity)
        }
        """
    }

    func dispatch(access: String = "", answers: [String]? = nil) -> String {
        let response: String
        if var arms = answers, !arms.isEmpty {
            if arms.count < replies.count {
                arms.append("""
                    default:
                        if let requested { throw SwiftTLA.ModelCompositionError.wrongReply(expected: requested, actual: nil) }
                        return nil
                    """)
            }
            response = """
                @_documentation(visibility: internal)
                public func _observation(matching requested: \(nativeStringType)?, recording: \(nativeBoolType))
                    throws -> SwiftTLA.TransitionEffectObservation? {
                    switch self {
                    \(arms.joined(separator: "\n"))
                    }
                }
                """
        } else {
            response = ""
        }
        return """
        public enum StepReply: \(answers == nil ? "Sendable" : "SwiftTLA._LinkedReply") {
            \(replies.joined(separator: "\n"))
            \(response)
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
        public enum StepReply: SwiftTLA._LinkedReply {}
        public mutating func step(_ input: StepInput, _swiftTLAChoices: SwiftTLA.ChoiceScript?,
                                  _swiftTLAAssertions: SwiftTLA._AuthoredAssertions?) throws(SwiftTLA.Refusal) -> StepReply {}
        """

    /// A process-only receiver has a roster but no deliverable action.
    static func noInputReceiver(action: String, hasCases: Bool = true) -> String {
        noInputStep + "\n" + """
        @_documentation(visibility: internal)
        public static func _stepInput(_ action: \(action)) -> StepInput? { \(hasCases ? "nil" : "") }
        @_documentation(visibility: internal)
        public static func _deliveryOperation(_ input: StepInput) -> (index: \(nativeIntType), action: \(action)) {}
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
        var lifts: [String] = [], answers: [String] = []
        var operations: [(name: String, pattern: String, action: String)] = []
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
            let arguments = bindings.enumerated().map { $1.argumentPrefix + "_v\($0)" }
            let own = ".\(name)\(ValueStep.payload(arguments))"
            if !allInputs {
                let types = try authoredParameterTypes(method.name, count: bindings.count)
                let fields = zip(bindings, types).map { $0.declarationPrefix + $1 }
                steps.requests.append("case \(name)\(ValueStep.payload(fields))")
                lifts.append("case \(pattern): return \(own)")
            }
            let tag = Name.unescaped(method.name)
            if holder != nil {
                operations.append((tag, ".\(name)", "._input(input)"))
            } else {
                operations.append((tag, allInputs ? ".\(name)" : pattern, allInputs ? "input" : own))
            }
            if returnsValue(method.name) {
                answers.append("""
                    case .\(name)(let _value):
                    let operation = \(model.typeName)._LinkedOperation_\(method.name)
                    if let requested, requested != operation {
                        throw SwiftTLA.ModelCompositionError.wrongReply(expected: requested, actual: operation)
                    }
                    return recording ? try SwiftTLA._linkedResult(_value, operation: operation) : nil
                    """)
            }
        }
        let request = allInputs ? "public typealias StepInput = \(model.inputActionType)"
            : steps.requestType(owner: holder == nil ? nil : model.inputActionType, lifts: lifts)
        let leaf = allInputs ? "_action" : """
            switch _action {
            \(lifts.joined(separator: "\n"))
            default: return nil
            }
            """
        let action = holder == nil ? model.inputActionType : "_SwiftTLASystem.Action"
        let extract = holder == nil ? leaf : """
            guard case ._input(let selected) = _action else { return nil }
            return selected
            """
        // LinkedDelivery.Admission uses canonical method order. Keep the action
        // used by formal labels and nested room checks with that same selection.
        let tags = operations.sorted { $0.name < $1.name }.enumerated().map { index, operation in
            "case \(operation.pattern): return (\(index), \(operation.action))"
        }
        let query = holder != nil && ownerQueries && !allInputs ? """
            fileprivate static func _stepInput(_ _action: \(model.inputActionType)) -> StepInput? {
                \(leaf)
            }
            """ : ""
        return try nativeDeclarations("""
            \(request)
            \(query)
            @_documentation(visibility: internal)
            public static func _stepInput(_ _action: \(action)) -> StepInput? {
                \(extract)
            }
            @_documentation(visibility: internal)
            public static func _deliveryOperation(_ input: StepInput) -> (index: \(nativeIntType), action: \(action)) {
                switch input {
                \(tags.joined(separator: "\n"))
                }
            }
            \(steps.dispatch(answers: answers))
            """)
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
        return try nativeDeclarations(steps.requestType() + "\n" + steps.dispatch(access: "@_spi(SwiftTLABinding) public "))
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
