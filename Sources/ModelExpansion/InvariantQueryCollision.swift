import SwiftSyntax
import SwiftTLACompilerSupport

/// Reserve only the selectors and queries actually generated for this owner.
enum InvariantQueryCollision {
    static func first(in model: StructDeclSyntax, generated: [DeclSyntax]) -> TokenSyntax? {
        let owner = model.name.sourceIdentifierName
        let names = Set(generated.compactMap { member($0, owner: owner)?.key })
        guard !names.isEmpty else { return nil }
        for parameter in model.genericParameterClause?.parameters ?? [] where names.contains(parameter.name.sourceIdentifierName) {
            if isType(parameter.name.sourceIdentifierName) { return parameter.name }
        }
        for item in model.memberBlock.members {
            if let match = member(item.decl, owner: owner), names.contains(match.key) { return match.token }
        }
        return nil
    }

    private static func isType(_ name: String) -> Bool {
        ["Invariant", "CheckedInvariant", "MachineInvariant", "OwnedState"].contains(name)
    }

    private static func member(_ declaration: DeclSyntax, owner: String) -> (key: String, token: TokenSyntax)? {
        if let variable = declaration.as(VariableDeclSyntax.self) {
            guard !variable.modifiers.contains(where: { $0.name.text == "static" }) else { return nil }
            return variable.bindings.lazy.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier }
                .first { $0.sourceIdentifierName == "satisfiesAll" }.map { ("satisfiesAll", $0) }
        }
        if let method = declaration.as(FunctionDeclSyntax.self) {
            guard !method.modifiers.contains(where: { $0.name.text == "static" }),
                  method.genericParameterClause == nil, method.signature.effectSpecifiers?.asyncSpecifier == nil else { return nil }
            let parameters = method.signature.parameterClause.parameters
            if method.name.sourceIdentifierName == "satisfiesAll", parameters.isEmpty { return ("satisfiesAll", method.name) }
            guard method.name.sourceIdentifierName == "satisfies", parameters.count == 1, let argument = parameters.first,
                  argument.firstName.text == "_", argument.ellipsis == nil,
                  let selector = ["Invariant", "CheckedInvariant", "MachineInvariant"].first(where: { name in
                      [name, "Self.\(name)", "\(owner).\(name)"].contains(argument.type.trimmedDescription)
                  }),
                  let result = method.signature.returnClause?.type.trimmedDescription,
                  ["Bool", "Swift.Bool", "SwiftTLA.TLAValue.BooleanLiteralType"].contains(result) else { return nil }
            return ("satisfies(\(selector))", method.name)
        }
        guard let token = declaration.asProtocol(NamedDeclSyntax.self)?.name, isType(token.sourceIdentifierName) else { return nil }
        return (token.sourceIdentifierName, token)
    }
}
