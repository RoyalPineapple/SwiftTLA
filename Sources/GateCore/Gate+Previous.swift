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
