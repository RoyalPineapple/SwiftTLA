import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompilerSupport

/// Carries an authored library to the model compiler and makes its Swift calls type-check inside `#spec`.
public protocol LibraryExpansion: MemberMacro, ExtensionMacro {}

extension LibraryExpansion {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let library = declaration.as(EnumDeclSyntax.self),
              !library.memberBlock.members.contains(where: { $0.decl.is(EnumCaseDeclSyntax.self) }) else {
            throw LibraryDeclarationError()
        }
        let name = library.name.sourceIdentifierName
        // A linked library contributes helper functions and their nested types. LinkedDeclarations
        // gets the formal module as a TLASpec value. Reparsing its Swift builder can exhaust the stack.
        var helpers = library
        helpers.memberBlock.members = library.memberBlock.members.filter { !$0.decl.is(VariableDeclSyntax.self) }
        let source = StringLiteralExprSyntax(content: sharedSource(of: helpers, dropping: "TLALibrary"))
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
