import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompilerSupport

/// Keep the same authored helpers and nested types in the plugin and the engine generator.
/// The linked formal module provides the stored declarations separately.
package func librarySource(of library: EnumDeclSyntax) -> String {
    librarySyntax(of: library).trimmedDescription
}

package func librarySyntax(of library: EnumDeclSyntax) -> EnumDeclSyntax {
    var helpers = library
    helpers.memberBlock.members = library.memberBlock.members.filter { !$0.decl.is(VariableDeclSyntax.self) }
    return sharedSyntax(of: helpers, dropping: "TLALibrary").cast(EnumDeclSyntax.self)
}

package func libraryDeclaration(_ declaration: some DeclGroupSyntax) throws -> EnumDeclSyntax {
    guard let library = declaration.as(EnumDeclSyntax.self),
          !library.memberBlock.members.contains(where: { $0.decl.is(EnumCaseDeclSyntax.self) }) else {
        throw LibraryDeclarationError()
    }
    return library
}

/// Supplies a linked library's helper declarations and typed expressions to the model compiler.
public protocol LibraryExpansion: MemberMacro, ExtensionMacro {}

extension LibraryExpansion {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let library = try libraryDeclaration(declaration)
        let name = library.name.sourceIdentifierName
        let source = StringLiteralExprSyntax(content: librarySource(of: library))
        let overloads = HelperFunctionSyntax.staticFunctions(in: library.memberBlock.members)
            .filter { function in
                !function.modifiers.contains { ["private", "fileprivate"].contains($0.name.text) }
            }
            .compactMap { HelperFunctionSyntax.modelExpressionOverload($0, library: name) }
        return ["private static let _tlaSource: Swift.String = \(source)"] + overloads
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let library = declaration.as(EnumDeclSyntax.self) else { return [] }
        let access = sharedAccess(of: library)
        return [try ExtensionDeclSyntax("""
        extension \(type.trimmed): SwiftTLA.TLALinked {
            \(raw: access)static var tlaSwiftName: Swift.String { \(literal: library.name.sourceIdentifierName) }
            \(raw: access)static var tlaLinkage: SwiftTLA.TLALinkage { .librarySource(_tlaSource) }
        }
        """)]
    }
}

private struct LibraryDeclarationError: Error, CustomStringConvertible {
    var description: String { "@TLALibrary requires a case-less enum containing static helper functions." }
}
