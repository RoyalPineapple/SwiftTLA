import SwiftSyntax
import SwiftTLACompilerSupport

/// Both expansion hosts provide the final owner declarations here. A query on
/// State, Snapshot or Machine alone does not occupy a name on the model.
enum InvariantQueryCollision {
    static func first(in model: StructDeclSyntax, generated: [DeclSyntax]) -> TokenSyntax? {
        let names = Set(generated.compactMap { member($0, owner: model.name.sourceIdentifierName)?.sourceIdentifierName })
        guard !names.isEmpty else { return nil }
        for parameter in model.genericParameterClause?.parameters ?? [] where names.contains(parameter.name.sourceIdentifierName) {
            if isType(parameter.name.sourceIdentifierName) { return parameter.name }
        }
        for item in model.memberBlock.members {
            if let token = member(item.decl, owner: model.name.sourceIdentifierName),
               names.contains(token.sourceIdentifierName) { return token }
        }
        return nil
    }

    private static func isType(_ name: String) -> Bool {
        ["Invariant", "SnapshotInvariant", "MachineInvariant", "OwnedState"].contains(name)
    }

    private static func member(_ declaration: DeclSyntax, owner: String) -> TokenSyntax? {
        if let variable = declaration.as(VariableDeclSyntax.self) {
            guard !variable.modifiers.contains(where: { $0.name.text == "static" }) else { return nil }
            return variable.bindings.lazy.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier }
                .first { $0.sourceIdentifierName == "satisfiesAll" }
        }
        if let method = declaration.as(FunctionDeclSyntax.self) {
            guard !method.modifiers.contains(where: { $0.name.text == "static" }),
                  method.genericParameterClause == nil, method.signature.effectSpecifiers?.asyncSpecifier == nil else { return nil }
            let parameters = method.signature.parameterClause.parameters
            if method.name.sourceIdentifierName == "satisfiesAll", parameters.isEmpty { return method.name }
            guard method.name.sourceIdentifierName == "satisfies", parameters.count == 1, let argument = parameters.first,
                  argument.firstName.text == "_", argument.ellipsis == nil,
                  ["Invariant", "Self.Invariant", "\(owner).Invariant"].contains(argument.type.trimmedDescription),
                  let result = method.signature.returnClause?.type.trimmedDescription,
                  ["Bool", "Swift.Bool", "SwiftTLA.TLAValue.BooleanLiteralType"].contains(result) else { return nil }
            return method.name
        }
        guard let token = declaration.asProtocol(NamedDeclSyntax.self)?.name, isType(token.sourceIdentifierName) else { return nil }
        return token
    }
}
