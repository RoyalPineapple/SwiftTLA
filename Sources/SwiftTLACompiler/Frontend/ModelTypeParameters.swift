import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

/// The type parameters of a model declaration, such as `Key` in `enum Closure<Key: TLAKey>`.
///
/// Each one must be `TLAKey` and nothing more: a key supports equality only. A model that cannot see
/// what its keys are, or order them, behaves the same for every key type, so a check over a few model
/// values covers every key type. (`TLAKey` is `Hashable & Sendable` plus the formal projection the
/// generated machine needs to compare runs with TLC.)
package enum ModelTypeParameters {
    package static func read(_ declaration: some DeclGroupSyntax) throws -> [String] {
        guard let generic = declaration.asProtocol(WithGenericParametersSyntax.self),
              let clause = generic.genericParameterClause else { return [] }
        if let condition = clause.genericWhereClause ?? whereClause(of: declaration) {
            throw SourceParseDiagnostic(
                message: "A model's type parameters take no where clause: declare each one as <Key: TLAKey>.",
                source: condition)
        }
        return try clause.parameters.map { parameter in
            let name = parameter.name.sourceIdentifierName
            guard parameter.specifier == nil else {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) must be a type declared as <\(name): TLAKey>.",
                    source: parameter)
            }
            let protocols = parameter.inheritedType.map(protocolNames) ?? []
            if protocols.contains("Comparable") {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) has no order: declare it TLAKey, without Comparable.",
                    source: parameter)
            }
            guard protocols.contains("TLAKey") else {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) must be declared <\(name): TLAKey>.", source: parameter)
            }
            if let extra = protocols.first(where: { $0 != "TLAKey" }) {
                throw SourceParseDiagnostic(
                    message: "A model's type parameter \(name) supports equality only: declare it TLAKey, without \(extra).",
                    source: parameter)
            }
            return name
        }
    }

    /// The type parameters of the model that encloses a macro's declaration, innermost model first.
    package static func enclosing(_ lexicalContext: [Syntax]) -> [String] {
        lexicalContext.flatMap { context -> [String] in
            context.asProtocol(WithGenericParametersSyntax.self)?.genericParameterClause?.parameters
                .map(\.name.sourceIdentifierName) ?? []
        }
    }

    /// Whether `type` names one of `typeParameters`, itself or as a generic argument.
    package static func mentions(_ type: TypeSyntax, _ typeParameters: [String]) -> Bool {
        !typeParameters.isEmpty && type.tokens(viewMode: .sourceAccurate).contains { typeParameters.contains($0.text) }
    }

    private static func whereClause(of declaration: some DeclGroupSyntax) -> GenericWhereClauseSyntax? {
        declaration.as(EnumDeclSyntax.self)?.genericWhereClause ?? declaration.as(StructDeclSyntax.self)?.genericWhereClause
    }

    /// The protocols a constraint names: `A & B` gives both. A spelling that is not a plain, `Swift.`- or
    /// `SwiftTLA.`-qualified protocol name is kept whole, so it is reported as an extra constraint.
    private static func protocolNames(_ type: TypeSyntax) -> [String] {
        if let composition = type.as(CompositionTypeSyntax.self) {
            return composition.elements.flatMap { protocolNames($0.type) }
        }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
            return [identifier.name.sourceIdentifierName]
        }
        if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
           ["Swift", "SwiftTLA"].contains(member.baseType.trimmedDescription) {
            return [member.name.sourceIdentifierName]
        }
        return [type.trimmedDescription]
    }
}
