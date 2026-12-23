import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import Testing
@testable import SwiftTLAModelExpansion

/// Each mark's own macro refuses a place in an extension. Its lexical context is the extension in whichever file it
/// is written, so this holds for an extension in another file too.
struct ExtensionMarkExpansionTests {
    private static func message(_ mark: String) -> String {
        "SwiftTLA reads @\(mark.split(separator: ".").last.map(String.init) ?? mark) only in the @TLAModel struct's own body, "
            + "not in an extension. Move this into the struct."
    }

    @Test("A mark's macro refuses it in an extension", arguments: ExtensionMarkMembers.all)
    func refusedInExtension(_ mark: String, member: String) throws {
        let tree = Parser.parse(source: "extension Counter {\n    \(member)\n}")
        let extended = try #require(tree.statements.first?.item.as(ExtensionDeclSyntax.self))
        let declaration = try #require(extended.memberBlock.members.first?.decl)
        let attributes = declaration.asProtocol(WithAttributesSyntax.self)?.attributes
        let attribute = try #require(attributes?.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext(lexicalContext: declaration.allMacroLexicalContexts())
        do {
            _ = try MacroExpansionHost.FormalNameMacro.expansion(of: attribute, providingPeersOf: declaration, in: context)
            Issue.record("@\(mark) in an extension expanded")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == Self.message(mark))
            #expect(diagnostic.source.contains("@\(mark)"))
        }
    }

    @Test("An outputs enum in an extension is refused: it belongs inside its model's struct")
    func outputsEnumInExtensionRefused() throws {
        let tree = Parser.parse(source: "extension Counter {\n    @Outputs enum Said: Hashable, Sendable { case ticked }\n}")
        let extended = try #require(tree.statements.first?.item.as(ExtensionDeclSyntax.self))
        let declaration = try #require(extended.memberBlock.members.first?.decl)
        let attribute = try #require(declaration.as(EnumDeclSyntax.self)?.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext(lexicalContext: declaration.allMacroLexicalContexts())
        do {
            _ = try MacroExpansionHost.FormalNameMacro.expansion(of: attribute, providingPeersOf: declaration, in: context)
            Issue.record("An @Outputs enum in an extension expanded")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("Declare the @Outputs enum 'Said' inside its @TLAModel struct"))
        }
    }
}

enum ExtensionMarkMembers {
    static let all: [(String, String)] = [
        ("Action", "@Action mutating func reset() { count = 0 }"),
        ("Step", "@Step private mutating func advance() { count += 1 }"),
        ("Process", "@Process private static func run() async throws {}"),
        ("Outputs", "@Outputs(of: \\Self.child) private mutating func said(_ output: Out) {}"),
        ("Invariant", "@Invariant var small: Bool { count < 3 }"),
        ("Reachable", "@Reachable var two: Bool { count == 2 }"),
        ("Temporal", "@Temporal var grows: TemporalProperty { .always(true) }"),
        ("Constraint", "@Constraint var bounded: Bool { count < 4 }"),
        ("ActionConstraint", "@ActionConstraint func allowed(next: Self) -> Bool { true }"),
        ("Assumption", "@Assumption var holds: Bool { true }"),
        ("Fairness", "@Fairness func fair(_ id: Int) -> Bool { true }"),
        ("Symmetry", "@Symmetry var ids: Set<Int> { [] }"),
        ("StateView", "@StateView var view: Int { count }"),
        ("Refinement", "@Refinement var spec: Int { count }"),
        ("Fair", "@Fair mutating func push() { count += 1 }"),
        ("Unfair", "@Unfair private mutating func slip() { count += 1 }"),
        ("SwiftTLAMacros.Action", "@SwiftTLAMacros.Action mutating func clear() { count = 0 }")
    ]
}
