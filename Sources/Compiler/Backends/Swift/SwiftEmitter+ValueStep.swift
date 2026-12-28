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
        isolated: Bool, chooses: Bool, choiceCondition: String?, entry: (String) -> String
    ) -> String {
        let values = labels.indices.map { "_v\($0)" }
        let pattern = ".\(name)" + Self.payload(values.map { "let " + $0 })
        let arguments = zip(labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
        let hasReply = result != nil
        let target = isolated ? "_candidate" : "self"
        let call = "\(target).`\(method)`(\(arguments.joined(separator: ", ")))"
        var invoke = hasReply ? "try SwiftTLA._authoredResult(\(call))" : "try SwiftTLA._authoredStep(\(call))"
        // The own view blanks the method if it reaches a member. Its choice may be in
        // that member or an output handler. Keep one script for the whole call.
        if isolated {
            let body = hasReply ? "let _reply = \(invoke)" : invoke
            let result = hasReply ? "\nreturn _reply" : ""
            let condition = chooses ? "" : choiceCondition.map { "(when: \($0))" } ?? ""
            invoke = """
                try SwiftTLA._pickInPlace\(condition) {
                    var _candidate = self
                    \(body)
                    self = _candidate\(result)
                }
                """
        } else if let choiceCondition {
            invoke = "try SwiftTLA._pickInPlace(when: \(choiceCondition)) { \(invoke) }"
        } else if chooses {
            invoke = "try SwiftTLA._pickInPlace { \(invoke) }"
        }
        invoke = entry(invoke)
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
        """
        public enum StepReply: Sendable {
            \(replies.joined(separator: "\n"))
        }

        @discardableResult
        public mutating func step(_ input: StepInput) throws(SwiftTLA.Refusal) -> StepReply {
            try SwiftTLA._refusing { try _performStep(input) }
        }

        // Internal checking callers must see errors other than a modeled refusal.
        \(access)mutating func _performStep(_ input: StepInput) throws -> StepReply {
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
        public mutating func step(_ input: StepInput) throws(SwiftTLA.Refusal) -> StepReply {}
        """

    /// The input, its matching result, and the one dispatch on the authored value.
    /// The machine's action enum can also name process turns, so only its actual
    /// inputs cross the bridge. An action's identity survives even for equal result types.
    func valueStepMembers() throws -> [DeclSyntax] {
        let inputs = model.inputActions
        guard !inputs.isEmpty else { return try nativeDeclarations(Self.noInputStep) }
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let allInputs = inputs.count == model.api.actions.count && !model.surface.actionCases.values.contains {
            !modeled.contains($0.identifier)
        }
        var steps = ValueStep()
        var lifts: [String] = [], answers: [String] = []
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
            let pattern = steps.append(name, method: method.name, labels: method.labels,
                result: returnsValue(method.name) ? "_LinkedResult_\(method.name)" : nil,
                isolated: isolated, chooses: chooses, choiceCondition: reaches ? "Self._inputCanChoose" : nil) { invoke in
                asksEnabledness(api.compiledAction) ? enablednessAtEntry(invoke, onHeldMachine: false) : invoke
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
                answers.append("case .\(name)(let _value): return try? SwiftTLA._linkedResult(_value, "
                    + "operation: Self._LinkedOperation_\(method.name))")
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
        if !answers.isEmpty {
            // A holder receives a system envelope. Lift only a caller's own action
            // before running the shared typed operation and routing its reply.
            let admission: String
            if model.surface.isOwnPart {
                let cases = inputs.compactMap { action, method -> String? in
                    guard returnsValue(method.name) else { return nil }
                    let role = WiredSystemSyntax.inputCaseName(method.name)
                    return "case .`\(role)`(let _own): guard case .\(action.swiftIdentifier) = _own else { return nil }; _action = _own"
                }
                admission = """
                    let _action: OwnMachine.Action
                    switch _input {
                    \(cases.joined(separator: "\n"))
                    default: return nil
                    }
                    guard let request = Self._stepInput(_action),
                    """
            } else {
                admission = "guard Machine._hasReply(_input), let request = Self._stepInput(_input),"
            }
            if answers.count < inputs.count { answers.append("default: return nil") }
            members += try nativeDeclarations("""
                public mutating func _answer(_ _input: _Input) -> SwiftTLA.TransitionEffectObservation? {
                    \(admission)
                          let reply = try? step(request) else { return nil }
                    switch reply {
                    \(answers.joined(separator: "\n"))
                    }
                }
                """)
        }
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
                choiceCondition: nil, entry: { $0 })
        }
        return try nativeDeclarations(steps.requestType + "\n" + steps.dispatch(access: "@_spi(SwiftTLABinding) public "))
    }

    /// Validate the ingress bridge against the checked specialization. Both the
    /// machine and Swift callers use the dispatch defined with the actions.
    static func validateBoundInputs(_ binding: Gate.Result.Binding) throws {
        let owner = binding.owner
        let methods = binding.actionMethods
        guard let model = owner.resolvedOwner ?? owner.model, let inputs = owner.authoredInputs,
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
