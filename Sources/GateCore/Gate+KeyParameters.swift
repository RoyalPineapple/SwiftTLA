import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    /// One reading of the declaration supplies both type resolution and specialization.
    package struct TypeParameters: Sendable {
        package var keys: [String] = []
        package var values: [String] = []
        package var models: [String] = []
        package var isTemplate: Bool { !values.isEmpty || !models.isEmpty }
    }

    package static func typeParameters(_ declaration: StructDeclSyntax) throws(HeaderError) -> TypeParameters {
        var parameters = TypeParameters()
        guard let clause = declaration.genericParameterClause else { return parameters }
        if let condition = clause.genericWhereClause ?? declaration.genericWhereClause {
            throw HeaderError(
                message: "A model's type parameters take no where clause. Put TLAKey, Sendable or Model on each parameter.",
                source: condition)
        }
        var declared: Set<String> = []
        for parameter in clause.parameters {
            let name = Name.unescaped(parameter.name.text)
            guard parameter.specifier == nil else {
                throw HeaderError(
                    message: "A model's type parameter \(name) must be a type declared as <\(name): TLAKey>.",
                    source: parameter)
            }
            let protocols = parameter.inheritedType.map(protocolNames) ?? []
            guard declared.insert(name).inserted else {
                throw HeaderError(message: "Duplicate type parameter \(name).", source: parameter.name)
            }
            if protocols == ["Sendable"] {
                parameters.values.append(name)
                continue
            }
            if protocols == ["Model"] {
                parameters.models.append(name)
                continue
            }
            if protocols.contains("Comparable") {
                throw HeaderError(
                    message: "A model's type parameter \(name) has no order: declare it TLAKey, without Comparable.",
                    source: parameter)
            }
            guard protocols.contains("TLAKey") else {
                throw HeaderError(
                    message: "A model's type parameter \(name) must be declared <\(name): TLAKey> for a key, "
                        + "<\(name): Sendable> for a stored value or <\(name): Model> for an owned model.", source: parameter)
            }
            if let extra = protocols.first(where: { $0 != "TLAKey" }) {
                throw HeaderError(
                    message: "A model's type parameter \(name) supports equality only: declare it TLAKey, without \(extra).",
                    source: parameter)
            }
            parameters.keys.append(name)
        }
        return parameters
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
