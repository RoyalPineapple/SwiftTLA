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
