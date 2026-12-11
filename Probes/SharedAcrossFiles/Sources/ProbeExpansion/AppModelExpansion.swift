import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxMacros

/// The model macro, written once in the library: an author's plugin only supplies `linkedSources`.
public protocol AppModelExpansion: MemberMacro { static var linkedSources: [String] { get } }

extension AppModelExpansion {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let count = linkedSources.count
        return ["static let linkedDeclarationCount: Int = \(raw: count)"]
    }
}

/// Fills in a model plugin from the list of linked declarations: `@main @TLAModelPlugin(A.self, B.self) struct Plugin {}`.
@attached(member, names: named(Model), named(providingMacros), named(init))
@attached(extension, conformances: CompilerPlugin)
public macro TLAModelPlugin(_ linked: Any.Type...) = #externalMacro(module: "ProbeMacros", type: "PluginBoilerplateMacro")
