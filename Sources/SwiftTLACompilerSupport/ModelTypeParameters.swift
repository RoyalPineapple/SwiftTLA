import SwiftSyntax
import SwiftTLA

/// The type parameters of a model declaration, such as `Key` in `enum Closure<Key: Hashable & Sendable>`.
///
/// Each one must be `Hashable & Sendable` and nothing more: a key supports equality only. A model that
/// cannot see what its keys are, or order them, behaves the same for every key type, so a check over a
/// few model values covers every key type.
package enum ModelTypeParameters {
    package static func read(_ declaration: some DeclGroupSyntax) throws -> [String] {
        guard let generic = declaration.asProtocol(WithGenericParametersSyntax.self),
              let clause = generic.genericParameterClause else { return [] }
        if let condition = clause.genericWhereClause ?? whereClause(of: declaration) {
            throw SourceParseDiagnostic(
                message: "A model's type parameters take no where clause: declare each one as <Key: Hashable & Sendable>.",
                source: condition)
        }
        return try clause.parameters.map { parameter in
            let name = parameter.name.sourceIdentifierName
            guard parameter.specifier == nil else {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) must be a type declared as <\(name): Hashable & Sendable>.",
                    source: parameter)
            }
            let protocols = parameter.inheritedType.map(protocolNames) ?? []
            if protocols.contains("Comparable") {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) has no order: declare it Hashable & Sendable, without Comparable.",
                    source: parameter)
            }
            guard protocols.contains("Hashable"), protocols.contains("Sendable") else {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) must be Hashable & Sendable.", source: parameter)
            }
            if let extra = protocols.first(where: { $0 != "Hashable" && $0 != "Sendable" }) {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) supports equality only: declare it Hashable & Sendable, without \(extra).",
                    source: parameter)
            }
            return name
        }
    }

    private static func whereClause(of declaration: some DeclGroupSyntax) -> GenericWhereClauseSyntax? {
        declaration.as(EnumDeclSyntax.self)?.genericWhereClause ?? declaration.as(StructDeclSyntax.self)?.genericWhereClause
    }

    /// The protocols a constraint names: `Hashable & Sendable` gives both. A spelling that is not a plain
    /// or `Swift.`-qualified protocol name is kept whole, so it is reported as an extra constraint.
    private static func protocolNames(_ type: TypeSyntax) -> [String] {
        if let composition = type.as(CompositionTypeSyntax.self) {
            return composition.elements.flatMap { protocolNames($0.type) }
        }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
            return [identifier.name.sourceIdentifierName]
        }
        if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
           member.baseType.trimmedDescription == "Swift" {
            return [member.name.sourceIdentifierName]
        }
        return [type.trimmedDescription]
    }
}
