import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel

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
        let machine = model.machineName
        let inputs = model.inputActions
        guard !inputs.isEmpty else { return try nativeDeclarations(Self.noInputStep) }
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let allInputs = inputs.count == model.api.actions.count && !model.surface.actionCases.values.contains {
            !modeled.contains($0.identifier)
        }
        var requests: [String] = [], replies: [String] = [], lifts: [String] = [], bodies: [String] = [], answers: [String] = []
        for (api, method) in inputs {
            let bindings = api.bindings.filter(\.isPublic)
            let values = bindings.indices.map { "_v\($0)" }
            let arguments = zip(method.labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            func payload(_ parts: [String]) -> String { parts.isEmpty ? "" : "(" + parts.joined(separator: ", ") + ")" }
            let name = api.swiftIdentifier
            let pattern = ".\(name)" + payload(values.map { "let " + $0 })
            if !allInputs {
                let fields = try bindings.map { binding in
                    "\(binding.argumentPrefix)\(try swiftType(bindingType(binding.binder)))"
                }
                let carried = zip(bindings, values).map { binding, value in binding.argumentPrefix + value }
                requests.append("case \(name)\(payload(fields))")
                lifts.append("case \(pattern): return .\(name)\(payload(carried))")
            }

            let authored = model.surface.authoredStruct
            let reaches = model.surface.memberActions.contains(method.name)
            let chooses = authored?.choosingInputs.contains(method.name) == true
            // A declaration can lack the full refusal proof when it references another file.
            // Keep each attempt private until the method has returned.
            let isolated = authored?.inPlaceSteps.contains(method.name) != true
                && (reaches || authored?.pickingSteps.contains(method.name) != true)
            let target = isolated ? "_candidate" : "self"
            let call = "\(target).`\(method.name)`(\(arguments.joined(separator: ", ")))"
            var invoke = returnsValue(method.name) ? "try SwiftTLA._authoredResult(\(call))" : "try SwiftTLA._authoredStep(\(call))"
            // The own view blanks the method if it reaches a member. Its choice may be in
            // that member or an output handler. Keep one script for the whole call.
            if isolated {
                let body = returnsValue(method.name) ? "let _reply = \(invoke)" : invoke
                let result = returnsValue(method.name) ? "\nreturn _reply" : ""
                let condition = reaches && !chooses ? "(when: Self._inputCanChoose)" : ""
                invoke = """
                    try SwiftTLA._pickInPlace\(condition) {
                        var _candidate = self
                        \(body)
                        self = _candidate\(result)
                    }
                    """
            } else if reaches {
                invoke = "try SwiftTLA._pickInPlace(when: Self._inputCanChoose) { \(invoke) }"
            } else if chooses {
                invoke = "try SwiftTLA._pickInPlace { \(invoke) }"
            }
            if asksEnabledness(api.compiledAction) {
                invoke = "try SwiftTLA._withAuthoredEnablednessInPlace({ (_action: \(machine).Action, _start: Self) in "
                    + "try \(machine)._heldMachine(_start).isEnabled(_action) }) { \(invoke) }"
            }
            if returnsValue(method.name) {
                replies.append("case \(name)(_LinkedResult_\(method.name))")
                bodies.append("case \(pattern): return .\(name)(\(invoke))")
                answers.append("case .\(name)(let _value): return try? SwiftTLA._linkedResult(_value, "
                    + "operation: Self._LinkedOperation_\(method.name))")
            } else {
                replies.append("case \(name)")
                bodies.append("case \(pattern):\n\(invoke)\nreturn .\(name)")
            }
        }
        let request = allInputs ? "public typealias StepInput = \(model.inputActionType)" : """
            public enum StepInput: Sendable {
                \(requests.joined(separator: "\n"))
            }
            """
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

            public enum StepReply: Sendable {
                \(replies.joined(separator: "\n"))
            }

            @discardableResult
            public mutating func step(_ input: StepInput) throws(SwiftTLA.Refusal) -> StepReply {
                try SwiftTLA._refusing { try _performStep(input) }
            }

            // Internal checking callers must see errors other than a modeled refusal.
            mutating func _performStep(_ input: StepInput) throws -> StepReply {
                switch input {
                \(bodies.joined(separator: "\n"))
                }
            }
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
