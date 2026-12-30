import SwiftSyntax

extension Gate {
    /// The model one move ago, which the library lends to a check about moves:
    /// `@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }`.
    package static let previous = "previous"

    package static let previousOnlyInChecks = "`previous` is the model one move ago. Read it only in an @Invariant: a step "
        + "that depends on its own history keeps what it needs in state."

    /// Whether a claim's body reads `previous`, the model before the move, and so is a claim about moves. A closure
    /// parameter, a function parameter or a local `let` named `previous` is that value, as in Swift.
    package static func readsPrevious(_ body: some SyntaxProtocol) -> Bool {
        body.tokens(viewMode: .sourceAccurate).contains { token in
            guard token.text == previous, let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                  let access = reference.parent?.as(MemberAccessExprSyntax.self) else { return false }
            if access.base?.id == reference.id { return previousBase(access.base) }
            return access.parent?.as(MemberAccessExprSyntax.self)?.base?.id == access.id
                && explicitPrevious(ExprSyntax(access))
        }
    }

    /// The same lexical rule governs the claim classification and the native helper.
    package static func previousBase(_ base: ExprSyntax?) -> Bool {
        if let reference = base?.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text == previous && !isShadowed(reference.baseName)
        }
        return explicitPrevious(base)
    }

    /// A local named previous does not shadow self.previous. A real property on
    /// this type still wins over the extension on CheckableModel.
    package static func explicitPrevious(_ base: ExprSyntax?) -> Bool {
        guard let access = base?.as(MemberAccessExprSyntax.self),
              access.declName.baseName.text == previous,
              access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return false }
        var parent = access.parent
        while let node = parent {
            if let owner = node.as(StructDeclSyntax.self) {
                return !owner.memberBlock.members.contains { member in
                    member.decl.as(VariableDeclSyntax.self)?.bindings.contains {
                        $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == previous
                    } == true
                }
            }
            parent = node.parent
        }
        return true
    }

    /// Whether `previous` at `token` names a value declared around it rather than the model one move ago.
    private static func isShadowed(_ token: TokenSyntax) -> Bool {
        var child = Syntax(token)
        while let parent = child.parent {
            if let closure = parent.as(ClosureExprSyntax.self), let parameters = closure.signature?.parameterClause {
                if let shorthand = parameters.as(ClosureShorthandParameterListSyntax.self),
                   shorthand.contains(where: { $0.name.text == previous }) { return true }
                if let full = parameters.as(ClosureParameterClauseSyntax.self),
                   full.parameters.contains(where: { ($0.secondName ?? $0.firstName).text == previous }) { return true }
            }
            if let function = parent.as(FunctionDeclSyntax.self),
               function.signature.parameterClause.parameters.contains(where: { ($0.secondName ?? $0.firstName).text == previous }) {
                return true
            }
            if let items = parent.as(CodeBlockItemListSyntax.self) {
                for item in items where item.position < child.position {
                    let names = item.tokens(viewMode: .sourceAccurate).filter {
                        $0.text == previous && ($0.parent?.is(IdentifierPatternSyntax.self) == true
                            || $0.parent?.is(OptionalBindingConditionSyntax.self) == true)
                    }
                    if !names.isEmpty, item.item.is(VariableDeclSyntax.self) || item.item.is(GuardStmtSyntax.self) { return true }
                }
            }
            child = parent
        }
        return false
    }

    /// Whether a check of the model reads `previous`.
    static func checksReadPrevious(_ members: MemberBlockSyntax) -> Bool {
        members.members.contains { member in
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes else { return false }
            return attributes.contains { $0.as(AttributeSyntax.self).flatMap(attributeName).flatMap(CheckingRole.init) != nil }
                && readsPrevious(member.decl)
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
