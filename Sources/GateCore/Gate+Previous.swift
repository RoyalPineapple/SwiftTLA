import SwiftSyntax

extension Gate {
    /// The model one move ago, which the library lends to a check about moves:
    /// `@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }`.
    package static let previous = "previous"

    static let previousOnlyInChecks = "`previous` is the model one move ago. Read it only in an @Invariant: a step "
        + "that depends on its own history keeps what it needs in state."

    /// Whether a claim's body reads `previous`, the model before the move, and so is a claim about moves.
    package static func readsPrevious(_ body: some SyntaxProtocol) -> Bool {
        body.tokens(viewMode: .sourceAccurate).contains { token in
            token.text == previous && token.parent?.is(DeclReferenceExprSyntax.self) == true
                && token.parent?.parent?.as(MemberAccessExprSyntax.self)?.base?.id == token.parent?.id
        }
    }

    /// Whether a check of the model reads `previous`. A check may not give its own value that name: a claim about
    /// moves is told from a claim about states by that word alone.
    static func checksReadPrevious(_ members: MemberBlockSyntax) throws(HeaderError) -> Bool {
        var reads = false
        for member in members.members {
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes,
                  attributes.contains(where: { $0.as(AttributeSyntax.self).flatMap(attributeName).flatMap(CheckingRole.init) != nil })
            else { continue }
            for token in member.decl.tokens(viewMode: .sourceAccurate) where token.text == previous {
                if let parent = token.parent, parent.is(ClosureShorthandParameterSyntax.self) || parent.is(ClosureParameterSyntax.self)
                    || parent.is(IdentifierPatternSyntax.self) {
                    throw HeaderError(message: "`previous` is the model one move ago. Give this value another name.",
                        source: token)
                }
            }
            reads = reads || readsPrevious(member.decl)
        }
        return reads
    }

    /// In a model whose checks read `previous`, a member of that name would hide the model one move ago.
    static func refusePreviousMember(_ declaration: DeclSyntax) throws(HeaderError) {
        let names: [TokenSyntax]
        if let variable = declaration.as(VariableDeclSyntax.self) {
            names = variable.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier }
        } else if let function = declaration.as(FunctionDeclSyntax.self) {
            names = [function.name]
        } else {
            names = []
        }
        if let name = names.first(where: { $0.text == previous }) {
            throw HeaderError(message: "`previous` is the model one move ago, which checks read. Give this member "
                + "another name.", source: name)
        }
    }
}
