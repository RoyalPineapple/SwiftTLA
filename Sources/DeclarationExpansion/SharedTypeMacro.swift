import SwiftBasicFormat
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLACompilerSupport

/// `@TLAShared` on a struct or enum that several models use from another module.
///
/// It emits the declaration's source (`_tlaSource`, its trimmed syntax: no offsets or trivia) and the `TLALinked`
/// conformance that carries it to a model plugin that links the type. Its formal conformance is the one a model adds
/// to the same declaration nested in it, written by the same expansion (`_TLARecordValue`, `_TLAFiniteEnum` or
/// `_TLAValueEnum`).
public protocol SharedTypeExpansion: MemberMacro, ExtensionMacro {}

private struct SharedRecord: RecordValueExpansion {}
private struct SharedFiniteEnum: FiniteEnumExpansion {}
private struct SharedValueEnum: ValueEnumExpansion {}
private struct SharedVariant: VariantValueExpansion {}

/// An enum with a payload case that does not say how it is a value: it is one as the same enum nested in a model is.
private func isVariant(_ declaration: some DeclGroupSyntax) -> Bool {
    guard let variant = declaration.as(EnumDeclSyntax.self), variant.genericParameterClause == nil,
          SourceDeclarationTypes.isPayloadEnum(variant) else { return false }
    return !SourceDeclarationTypes.inheritedTypeNames(in: variant.inheritanceClause).contains("TLAValueType")
}

/// The formal value macro a model attaches to a nested declaration, chosen from the declaration alone.
package enum NestedValueMacro: Equatable {
    case record, finiteEnum, valueEnum

    package init?(_ declaration: some DeclGroupSyntax) {
        if declaration.is(StructDeclSyntax.self) { self = .record; return }
        guard let value = declaration.as(EnumDeclSyntax.self) else { return nil }
        let inherited = SourceDeclarationTypes.inheritedTypeNames(of: value)
        let memberNames = Set(value.memberBlock.members.compactMap {
            $0.decl.as(VariableDeclSyntax.self)?.bindings.compactMap {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            }.first
        })
        if SourceDeclarationTypes.infersFiniteEnumConformance(inherited) || inherited.contains("FormalCollectionElement") {
            self = .finiteEnum
        } else if inherited.contains("FiniteTLAValueDomain"), !memberNames.contains("defaultValue"),
                  !memberNames.contains("finiteValues") {
            self = .finiteEnum
        } else if inherited.contains("TLAValueType"), !memberNames.contains("defaultValue") {
            self = .valueEnum
        } else {
            return nil
        }
    }

    package var attribute: AttributeSyntax {
        switch self {
        case .record: "@_TLARecordValue"
        case .finiteEnum: "@_TLAFiniteEnum"
        case .valueEnum: "@_TLAValueEnum"
        }
    }
}

extension SharedTypeExpansion {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard declaration.is(StructDeclSyntax.self) || declaration.is(EnumDeclSyntax.self) else {
            throw ModelMacroError.invalidSharedDeclaration
        }
        let source = StringLiteralExprSyntax(content: sharedSource(of: declaration))
        var members: [DeclSyntax] = ["\(raw: sharedAccess(of: declaration))static let _tlaSource: Swift.String = \(source)"]
        if isVariant(declaration) {
            members += try SharedVariant.expansion(of: node, providingMembersOf: declaration, conformingTo: protocols, in: context)
        }
        switch NestedValueMacro(declaration) {
        case .record: members += try SharedRecord.expansion(of: node, providingMembersOf: declaration, conformingTo: protocols, in: context)
        case .finiteEnum: members += try SharedFiniteEnum.expansion(of: node, providingMembersOf: declaration, conformingTo: protocols, in: context)
        case .valueEnum: members += try SharedValueEnum.expansion(of: node, providingMembersOf: declaration, conformingTo: protocols, in: context)
        case nil: break
        }
        return members
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let named = declaration.asProtocol(NamedDeclSyntax.self) else { return [] }
        var extensions: [ExtensionDeclSyntax] = []
        if isVariant(declaration) {
            extensions += try SharedVariant.expansion(
                of: node, attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, in: context)
        }
        switch NestedValueMacro(declaration) {
        case .record:
            extensions += try SharedRecord.expansion(
                of: node, attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, in: context)
        case .finiteEnum:
            extensions += try SharedFiniteEnum.expansion(
                of: node, attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, in: context)
        case .valueEnum, nil: break
        }
        // Swift leaves a conformance the macro lists to the macro, even one the declaration implies by naming a protocol
        // that refines it (`FiniteTLAValueDomain`), so the macro states it whenever Swift asks.
        if !isVariant(declaration),
           protocols.contains(where: { $0.trimmedDescription.split(separator: ".").last == "TLAValueType" }) {
            extensions.append(try ExtensionDeclSyntax("extension \(type.trimmed): SwiftTLA.TLAValueType {}"))
        }
        let access = sharedAccess(of: declaration)
        extensions.append(try ExtensionDeclSyntax("""
        extension \(type.trimmed): SwiftTLA.TLALinked {
            \(raw: access)static var tlaSwiftName: Swift.String { \(literal: named.name.text) }
            \(raw: access)static var tlaLinkage: SwiftTLA.TLALinkage { .source(_tlaSource) }
        }
        """))
        return extensions
    }
}

/// The declaration as a model plugin reads it: without its `@TLAShared` attribute, its access modifiers and its
/// trivia (comments and layout), so the text depends on the declaration's syntax alone.
package func sharedSource(of declaration: some DeclGroupSyntax, dropping attributeName: String = "TLAShared") -> String {
    sharedSyntax(of: declaration, dropping: attributeName).trimmedDescription
}

/// Both the linked text and the compiler's type index use this declaration.
package func sharedSyntax(of declaration: some DeclGroupSyntax, dropping attributeName: String = "TLAShared") -> DeclSyntax {
    let attributes = declaration.attributes.filter {
        $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.split(separator: ".").last?.description != attributeName
    }
    let modifiers = declaration.modifiers.filter {
        !["public", "package", "internal", "fileprivate", "private", "open"].contains($0.name.text)
    }
    let stripped = TriviaRemover(viewMode: .sourceAccurate).rewrite(
        Syntax(declaration.with(\.attributes, attributes).with(\.modifiers, modifiers)))
    return stripped.formatted().cast(DeclSyntax.self)
}

/// The access a shared type's generated members need to satisfy a public protocol for the type's own clients.
func sharedAccess(of declaration: some DeclGroupSyntax) -> String {
    for modifier in declaration.modifiers {
        switch modifier.name.text {
        case "public", "open": return "public "
        case "package": return "package "
        case "private", "fileprivate": return "fileprivate "
        default: continue
        }
    }
    return ""
}

private final class TriviaRemover: SyntaxRewriter {
    override func visit(_ token: TokenSyntax) -> TokenSyntax {
        token.with(\.leadingTrivia, []).with(\.trailingTrivia, [])
    }
}
