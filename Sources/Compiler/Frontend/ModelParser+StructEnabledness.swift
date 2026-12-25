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
    static let enablednessDeclarations = """
    private enum _EnabledStep: Sendable {
        case action(Action)
    }
    private func isEnabled(_ step: _EnabledStep) -> SwiftTLA.TLAValue.BooleanLiteralType {
        switch step {
        case .action(let action): return SwiftTLA._authoredIsEnabled(action, in: self)
        }
    }
    """
}

extension ParserSession {
    /// One action can step when it has a successor for the given argument.
    /// Use the same enabled-action nodes as a step query so guards and choices run in the real step.
    func decodeStructEnabledness(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        let selection: Gate.EnabledSelection
        do {
            selection = try Gate.enabledSelection(call, in: structActions)
        } catch {
            return invalidEnabledness(error.message, at: error.source)
        }
        let action = structActions[selection.index].name
        let formalName = action.tla ?? action.unescapedSwift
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
