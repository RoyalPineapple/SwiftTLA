import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    /// `isEnabled(_:)` as the author's struct answers it. The nested type makes Swift check selected cases against this
    /// model's generated Action, even for an action named next.
    ///
    /// While the machine runs a step, `isEnabled(.action(...))` asks the machine whether that action could run from the
    /// state the step started in: whether the argument is in the action's domain and some run of the action's own method
    /// completes there, as an `ENABLED` in a TLA+ action reads the state before the step. `isEnabled(.next)` is read only in
    /// a claim, which the generated machine evaluates: the reader rejects it in an action.
    static let enablednessDeclarations = """
    private enum _EnabledStep: Swift.Sendable {
        case next
        case action(Action)
    }
    private func isEnabled(_ step: _EnabledStep) -> Swift.Bool {
        guard case .action(let action) = step else {
            Swift.preconditionFailure("isEnabled(.next) is read only in a claim, through the generated machine.")
        }
        return SwiftTLA._authoredIsEnabled(action)
    }
    """
}

extension ParserSession {
    /// Next can step when any registered action has a successor for some legal arguments.
    /// Use the same enabled-action nodes as a step query so guards and choices run in the real step.
    func decodeStructEnabledness(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard let query = Self.onlyArgument(of: call) else {
            return invalidEnabledness("Use isEnabled(.next) or isEnabled(.action(.step)).", at: call)
        }
        if let member = query.as(MemberAccessExprSyntax.self), member.base == nil,
           member.declName.baseName.text == "next", let first = structActions.first {
            return structActions.dropFirst().reduce(StateExpr.enabledAction(first.formalName)) {
                .or($0, .enabledAction($1.formalName))
            }
        }
        guard let selection = query.as(FunctionCallExprSyntax.self),
              let member = selection.calledExpression.as(MemberAccessExprSyntax.self),
              member.base == nil, member.declName.baseName.text == "action",
              let step = Self.onlyArgument(of: selection) else {
            return invalidEnabledness("Use .next or .action with a case of this model's Action.", at: query)
        }
        return selectedActionEnabledness(step, scope: scope)
    }

    private func selectedActionEnabledness(_ step: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        let invocation = step.as(FunctionCallExprSyntax.self)
        guard let member = (invocation?.calledExpression ?? step).as(MemberAccessExprSyntax.self),
              member.base == nil || member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == StructModelSyntax.actionTypeName,
              member.declName.argumentNames == nil,
              let action = structActions.first(where: {
                  $0.function.name.sourceIdentifierName == member.declName.baseName.sourceIdentifierName
              }) else {
            return invalidEnabledness("Select a generated Action case of this model.", at: step)
        }
        if action.parameters.isEmpty, invocation == nil { return .enabledAction(action.formalName) }
        guard action.parameters.count <= 1 else {
            return invalidEnabledness("Select an action with at most one parameter, or use .next for the whole relation.", at: step)
        }
        guard let parameter = action.parameters.first, let invocation,
              let expression = Self.onlyArgument(of: invocation, label: parameter.label),
              let type = try? sourceTypeResolver.resolve(parameter.type),
              let value = decodeTypedFacadeValue(expression, scope: scope, expectedEnumType: type.enumerationType, expectedType: type)
        else {
            return invalidEnabledness("Supply the generated Action case's declared arguments and labels.", at: step)
        }
        return .enabledAction(action.formalName, argument: value)
    }

    private static func onlyArgument(of call: FunctionCallExprSyntax, label: String? = nil) -> ExprSyntax? {
        guard call.arguments.count == 1, let argument = call.arguments.first,
              argument.label?.text == label, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        return argument.expression
    }

    private func invalidEnabledness(_ message: String, at syntax: some SyntaxProtocol) -> StateExpr? {
        enablednessDiagnostic = enablednessDiagnostic ?? SourceParseDiagnostic(message: message, source: syntax)
        return nil
    }
}
