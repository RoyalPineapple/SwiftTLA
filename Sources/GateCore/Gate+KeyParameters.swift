import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    /// An equality-only key can be renamed without changing a step. An
    /// ordering, arithmetic or another constraint would invalidate that rule.
    static func keyParameters(_ declaration: StructDeclSyntax) throws(HeaderError) -> [String] {
        guard let clause = declaration.genericParameterClause else { return [] }
        if let condition = clause.genericWhereClause ?? declaration.genericWhereClause {
            throw HeaderError(
                message: "A model's type parameters take no where clause: declare each one as <Key: TLAKey>.",
                source: condition)
        }
        var names: [String] = []
        for parameter in clause.parameters {
            let name = Name.unescaped(parameter.name.text)
            guard parameter.specifier == nil else {
                throw HeaderError(
                    message: "A model's type parameter \(name) must be a type declared as <\(name): TLAKey>.",
                    source: parameter)
            }
            let protocols = parameter.inheritedType.map(protocolNames) ?? []
            if protocols.contains("Comparable") {
                throw HeaderError(
                    message: "A model's type parameter \(name) has no order: declare it TLAKey, without Comparable.",
                    source: parameter)
            }
            guard protocols.contains("TLAKey") else {
                throw HeaderError(
                    message: "A model's type parameter \(name) must be declared <\(name): TLAKey>.", source: parameter)
            }
            if let extra = protocols.first(where: { $0 != "TLAKey" }) {
                throw HeaderError(
                    message: "A model's type parameter \(name) supports equality only: declare it TLAKey, without \(extra).",
                    source: parameter)
            }
            guard !names.contains(name) else {
                throw HeaderError(message: "Duplicate key parameter \(name).", source: parameter.name)
            }
            names.append(name)
        }
        return names
    }

    /// The protocols a constraint names: `A & B` gives both. A spelling that is not a plain, `Swift.`- or
    /// `SwiftTLA.`-qualified protocol name is kept whole, so it is reported as an extra constraint.
    private static func protocolNames(_ type: TypeSyntax) -> [String] {
        if let composition = type.as(CompositionTypeSyntax.self) {
            return composition.elements.flatMap { protocolNames($0.type) }
        }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
            return [Name.unescaped(identifier.name.text)]
        }
        if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
           ["Swift", "SwiftTLA"].contains(member.baseType.trimmedDescription) {
            return [Name.unescaped(member.name.text)]
        }
        return [type.trimmedDescription]
    }
}
