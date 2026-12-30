import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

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

extension ParserSession {
    /// One action can step when it has a successor for the given argument.
    /// Use the same enabled-action nodes as a step query so guards and choices run in the real step.
    func decodeStructEnabledness(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        let selection: Gate.EnabledSelection
        do {
            selection = try Gate.enabledSelection(call, in: structActions, turns: selectedTurns)
        } catch {
            return invalidEnabledness(error.message, at: error.source)
        }
        let formalName: String
        switch selection.target {
        case .input(let index):
            let name = structActions[index].name
            formalName = name.tla ?? name.unescapedSwift
        case .turn(let site):
            guard site.path.isEmpty, structProcesses.indices.contains(site.process) else {
                return invalidEnabledness("Read an owned step on the checked composition.", at: call)
            }
            let process = structProcesses[site.process]
            guard process.checked.steps.indices.contains(site.ordinal),
                  process.plan.turns.indices.contains(site.ordinal), process.checked.steps[site.ordinal] == site.action else {
                return invalidEnabledness("This turn does not belong to the selected owner.", at: call)
            }
            return .enabledAction(process.plan.turns[site.ordinal].action)
        }
        guard let argument = selection.argument else { return .enabledAction(formalName) }
        guard let type = try? sourceTypeResolver.resolve(argument.type),
              let value = decodeTypedFacadeValue(argument.value, scope: scope, expectedEnumType: type.enumerationType, expectedType: type) else {
            return invalidEnabledness("Supply the generated Action case's declared arguments and labels.", at: argument.value)
        }
        return .enabledAction(formalName, argument: value)
    }

    private func invalidEnabledness(_ message: String, at syntax: some SyntaxProtocol) -> StateExpr? {
        enablednessDiagnostic = enablednessDiagnostic ?? SourceParseDiagnostic(message: message, source: syntax)
        return nil
    }
}
