import SwiftSyntax
import SwiftTLA
import struct SwiftTLACheckedModel.Name

extension StructModelSyntax {
    /// `isEnabled(_:)` as the author's struct answers it. The nested type makes Swift check selected cases against this
    /// model's generated Action.
    ///
    /// While the machine runs a step, `isEnabled(.action(...))` asks the machine whether that action could run from the
    /// state the step started in: whether the argument is in the action's domain and some run of the action's own method
    /// completes there, as an `ENABLED` in a TLA+ action reads the state before the step.
    static func enablednessDeclarations(targetBinding: Bool, holder: Bool) -> String {
        // A target-bound claim calls the selector from its original Swift file.
        let access = targetBinding ? "" : "private "
        let answer = holder ? "Self._swiftTLAEnabled(action, on: self, query: query)" : "self._bindingEnabled(action, query: query)"
        return """
        \(access)enum _EnabledStep: Sendable {
            case action(Action)
        }
        \(access)func isEnabled(_ step: _EnabledStep, _swiftTLAChoices: SwiftTLA.ChoiceScript? = nil,
                                _swiftTLAAssertions: SwiftTLA._AuthoredAssertions? = nil) -> SwiftTLA.TLAValue.BooleanLiteralType {
            let query = SwiftTLA._AuthoredCursor.Query.authored(choices: _swiftTLAChoices, assertions: _swiftTLAAssertions)
            switch step {
            case .action(let action):
                return query.answer { try \(answer) }
            }
        }
        """
    }
}

extension StructModelSyntax {
    /// A family can be named without any payload, or restricted to a process by
    /// supplying its first argument. These selectors never become sendable action cases.
    func fairnessTargets(access: String) -> String {
        var declarations = ["\(access)static var next: Self { Self() }"]
        for action in actions {
            let name = Name.unescaped(action.swiftName)
            if name != "next" { declarations.append("\(access)static var `\(name)`: Self { Self() }") }
            if let first = action.parameters.first {
                let argument = "\(first.label) _: \(first.type.trimmedDescription)"
                declarations.append("\(access)static func `\(name)`(\(argument)) -> Self { Self() }")
            }
        }
        return "\(access)struct FairnessTarget: Sendable {\n\(declarations.joined(separator: "\n"))\n}\n"
    }
}
