import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion

/// What swifttla-generate accepts beside the engine models.
@Suite("swifttla-generate expands a file of shared types and libraries")
struct EngineSourceLayoutTests {
    private static func expand(_ source: String) throws -> String {
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expanded
    }

    @Test("a shared type and a library in one file become plain Swift that a plugin can link")
    func sharedDeclarations() throws {
        let expanded = try Self.expand("""
            import SwiftTLA
            import SwiftTLADeclarations

            @TLAShared
            package struct Span: Hashable, Sendable {
                package let length: Int
            }

            @TLALibrary
            package enum Spans {
                package static func doubled(_ length: Int) -> Int { length + length }
            }
            """)
        #expect(!expanded.contains("@TLA"))
        #expect(expanded.contains("extension Span: SwiftTLA.TLALinked"))
        #expect(expanded.contains("extension Spans: SwiftTLA.TLALinked"))
    }

    @Test("a file that mixes a library with another declaration is refused", arguments: [
        "@TLALibrary enum Operators {}\n@TLAModel enum Model {}",
        "@TLALibrary enum Operators {}\nstruct Plain {}"
    ])
    func mixedFile(source: String) {
        #expect(throws: (any Error).self) { try Self.expand(source) }
    }
}
