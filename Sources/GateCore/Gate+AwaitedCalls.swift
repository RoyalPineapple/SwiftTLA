import SwiftSyntax

extension Gate {
    /// An await of a method on this model. Read both the authored call and the
    /// form left after the Swift writer has removed a plain `try`.
    package struct AwaitedCall {
        package let call: FunctionCallExprSyntax
        package let reference: DeclReferenceExprSyntax
        package var name: String { reference.baseName.identifier?.name ?? reference.baseName.text }

        package init?(_ expression: ExprSyntax) {
            var inner = expression
            var awaited = false
            while true {
                if let attempt = inner.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil {
                    inner = attempt.expression
                } else if let wait = inner.as(AwaitExprSyntax.self) {
                    inner = wait.expression
                    awaited = true
                } else { break }
            }
            guard awaited, let call = inner.as(FunctionCallExprSyntax.self),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            if let direct = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                reference = direct
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                reference = member.declName
            } else { return nil }
            guard reference.argumentNames == nil else { return nil }
            self.call = call
        }
    }

    /// The process and its procedures share this inventory with the authoring
    /// checks. An argument in `await consume(other())` is not itself awaited.
    package final class AwaitedCalls: SyntaxVisitor {
        package private(set) var order: [String] = []
        package private(set) var counts: [String: Int] = [:]
        package private(set) var boundResults: Set<String> = []
        package private(set) var foundAwait = false
        package var names: Set<String> { Set(counts.keys) }
        private(set) var calls: Set<SyntaxIdentifier> = []

        package init(in body: some SyntaxProtocol) {
            super.init(viewMode: .sourceAccurate)
            walk(body)
        }

        package override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
            if let value = node.initializer?.value, let invocation = AwaitedCall(value) {
                boundResults.insert(invocation.name)
            }
            return .visitChildren
        }

        package override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            foundAwait = true
            if let invocation = AwaitedCall(ExprSyntax(node)), calls.insert(invocation.call.id).inserted {
                if counts[invocation.name] == nil { order.append(invocation.name) }
                counts[invocation.name, default: 0] += 1
            }
            return .visitChildren
        }
    }
}

extension Gate {
    /// Only unqualified optional constructors are shorthand for a payload or its absence.
    package enum OptionalValue {
        case absent
        case present(ExprSyntax)

        package init?(_ expression: ExprSyntax) {
            if expression.is(NilLiteralExprSyntax.self) {
                self = .absent
                return
            }
            if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil,
               member.declName.argumentNames == nil, member.declName.baseName.text == "none" {
                self = .absent
                return
            }
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
                  member.declName.argumentNames == nil, member.declName.baseName.text == "some",
                  call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            self = .present(argument.expression)
        }
    }

    /// Read the two return forms of a Progress step before checking the payload.
    package enum ProgressReturn {
        case pending
        case completed(ExprSyntax?)

        package init?(_ expression: ExprSyntax) {
            if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil,
               member.declName.argumentNames == nil, member.declName.baseName.text == "pending" {
                self = .pending
                return
            }
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base == nil, member.declName.argumentNames == nil, member.declName.baseName.text == "completed",
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, call.arguments.count <= 1,
                  call.arguments.first?.label == nil else { return nil }
            self = .completed(call.arguments.first?.expression)
        }
    }
}
