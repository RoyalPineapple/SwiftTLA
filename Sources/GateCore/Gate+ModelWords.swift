import SwiftSyntax

/// The function spellings the model words had before they became macros. A leftover one gets one clear error.
extension Gate {
    private static let renamed: [String: (word: String, example: String)] = [
        "require": ("#when", "try #when(condition)"),
        "oneOf": ("#oneOf", "try #oneOf(values)"),
        "anyOf": ("#anyOf", "#anyOf(values)"),
        "choose": ("#choose", "#choose(from: members) { test }")
    ]

    package struct OldWord {
        package let call: FunctionCallExprSyntax
        package let name: String
        package let word: String
        package let example: String
        package var message: String { "`\(name)` is now `\(word)`: write `\(example)`." }
    }

    package static func oldWord(in declaration: some DeclGroupSyntax) -> OldWord? {
        let finder = OldSpellings(viewMode: .sourceAccurate)
        finder.walk(declaration)
        guard let (call, name) = finder.found.first(where: { !finder.declared.contains($0.name) }),
            let renamed = renamed[name] else { return nil }
        return OldWord(call: call, name: name, word: renamed.word, example: renamed.example)
    }

    private final class OldSpellings: SyntaxVisitor {
        var found: [(call: FunctionCallExprSyntax, name: String)] = []
        var declared: Set<String> = []

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = Self.oldName(node.calledExpression), renamed[name] != nil {
                let first = node.arguments.first
                let matches = name == "choose"
                    ? first?.label?.text == "from"
                    : node.arguments.count == 1 && first?.label == nil && node.trailingClosure == nil
                if matches { found.append((node, name)) }
            }
            return .visitChildren
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { declare(node.name) }
        override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind { declare(node.identifier) }
        override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind { declare(node.secondName ?? node.firstName) }
        override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind { declare(node.name) }
        override func visit(_ node: EnumCaseElementSyntax) -> SyntaxVisitorContinueKind { declare(node.name) }

        private func declare(_ name: TokenSyntax) -> SyntaxVisitorContinueKind {
            declared.insert(name.identifier?.name ?? name.text)
            return .visitChildren
        }

        /// `name` or `SwiftTLA.name`.
        private static func oldName(_ callee: ExprSyntax) -> String? {
            if let reference = callee.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
                return reference.baseName.identifier?.name ?? reference.baseName.text
            }
            guard let member = callee.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "SwiftTLA" else { return nil }
            return member.declName.baseName.identifier?.name ?? member.declName.baseName.text
        }
    }
}

extension Gate {
    /// The condition of `#when(condition)` or `#when(condition, "reason")`, or `nil` for any other spelling. The reason
    /// is one string literal with no interpolation: text for the application that never reads the state, so the
    /// model's meaning is the condition alone.
    package static func whenCondition(_ word: MacroExpansionExprSyntax) -> ExprSyntax? {
        whenCondition(word.arguments, trailingClosure: word.trailingClosure != nil)
    }

    /// `whenCondition(_:)` for the arguments of a `#when` written as a call.
    package static func whenCondition(_ arguments: LabeledExprListSyntax, trailingClosure: Bool) -> ExprSyntax? {
        guard !trailingClosure, let condition = arguments.first, condition.label == nil else { return nil }
        switch arguments.count {
        case 1: return condition.expression
        case 2:
            guard let reason = arguments.last, reason.label == nil, let text = reason.expression.as(StringLiteralExprSyntax.self),
                  text.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }) else { return nil }
            return condition.expression
        default: return nil
        }
    }

    /// How a step says no, for a refusal written any other way.
    package static let refusalShape =
        "A step says no with `guard condition else { throw reason }` or `try #when(condition)`, before its first change."

    /// The condition of `guard condition else { throw reason }`: one Boolean condition, and an `else` that only throws.
    package static func refusalCondition(_ check: GuardStmtSyntax) -> ExprSyntax? {
        guard check.conditions.count == 1, case .expression(let condition) = check.conditions.first?.condition,
              check.body.statements.count == 1, check.body.statements.first?.item.is(ThrowStmtSyntax.self) == true
        else { return nil }
        return condition
    }

    /// Why a `guard condition else { throw reason }` of the right shape is still refused, if it is.
    ///
    /// The generated machine treats only an error of the method's own named type as a refusal, so the method must
    /// say `throws(SomeError)`. The thrown value is never part of the model, so it must not trap or change anything:
    /// it is a case of the error, with names or literals as its payload.
    package static func refusalProblem(_ check: GuardStmtSyntax) -> String? {
        guard let thrown = check.body.statements.first?.item.as(ThrowStmtSyntax.self) else { return refusalShape }
        var node = check.parent
        while let current = node, !current.is(FunctionDeclSyntax.self) {
            if current.is(ClosureExprSyntax.self) || current.is(AccessorDeclSyntax.self) { return namedError }
            node = current.parent
        }
        guard let method = node?.as(FunctionDeclSyntax.self),
              let named = method.signature.effectSpecifiers?.throwsClause?.type?.trimmedDescription,
              named != "Never", !named.hasPrefix("any ") else { return namedError }
        return isPlainCase(thrown.expression) ? nil : plainReason
    }

    package static let namedError =
        "A step that says no with `guard … else { throw … }` names its error: `throws(SomeError)`."

    package static let plainReason =
        "A step says no by throwing a case of its error, with names or literals as the payload: `throw .soldOut(item)`."

    private static func isPlainCase(_ expression: ExprSyntax) -> Bool {
        if let call = expression.as(FunctionCallExprSyntax.self) {
            guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  isCaseName(call.calledExpression) else { return false }
            return call.arguments.allSatisfy { argument in
                let value = argument.expression
                return value.is(DeclReferenceExprSyntax.self) || isCaseName(value) || value.is(IntegerLiteralExprSyntax.self)
                    || value.is(BooleanLiteralExprSyntax.self)
                    || (value.as(StringLiteralExprSyntax.self)?.segments.allSatisfy { $0.is(StringSegmentSyntax.self) } ?? false)
            }
        }
        return isCaseName(expression)
    }

    private static func isCaseName(_ expression: ExprSyntax) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self) else { return false }
        guard let base = member.base else { return true }
        // A case of a named type, `OrderError.closed`; `item.next` could be any computed value.
        return base.as(DeclReferenceExprSyntax.self)?.baseName.text.first?.isUppercase == true
    }
}
