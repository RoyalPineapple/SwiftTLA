import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAEngineModels
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// The compiler parses a macro's expansion with its own parser. swift-syntax's `expand(macroSpecs:)`, which
/// swifttla-generate runs, parses each expansion again with SwiftParser's default nesting limit: 20 levels when
/// swift-syntax is built for debug, 256 for release. A model the plugin compiles may nest deeper than that.
@Suite("swifttla-generate writes the plugin's machine, or rejects only for its own parser limit")
struct GeneratorHostNestingLimitTests {
    static let name = "InitializationCertificate"

    @Test("a model whose machine nests deeper than 20 levels", .timeLimit(.minutes(1)))
    func deepMachine() async throws {
        // The plugin compiled this model into SwiftTLAEngineModels.
        _ = InitializationCertificate.Machine.self
        let fileName = "\(Self.name).swift"
        let source = try String(contentsOf: packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/\(fileName)"),
                                encoding: .utf8)
        let members = try CompiledModel(source: source, declarationNamed: Self.name, fileName: fileName).nativeMembers()
        let (deeperThanDefault, messages, expanded) = await onGeneratorStack {
            let exceedsLimit = members.contains { Parser.parse(source: $0.description).hasMaximumNestingLevelOverflow }
            let file = Parser.parse(source: source)
            let context = BasicMacroExpansionContext(
                sourceFiles: [file: .init(moduleName: "SwiftTLA", fullFilePath: fileName)])
            let expanded = file.expand(macroSpecs: MacroExpansionHost.macros, contextGenerator: { node in
                BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
            }, indentationWidth: .spaces(4))
            return (exceedsLimit, context.diagnostics.map(\.message), expanded.description)
        }

        if deeperThanDefault {
            // A debug build of swift-syntax: the host stops before its reparse, and says the model is valid.
            #expect(messages == [NestingLimitExceeded(code: "declaration `Machine`").description])
            #expect(messages.allSatisfy { $0.hasPrefix("The model is valid") })
        } else {
            // A release build: the host writes the members CompiledModel writes.
            #expect(messages.isEmpty, "\(messages)")
            let file = await onGeneratorStack { Parser.parse(source: expanded) }
            let model = try #require(file.statements.lazy
                .compactMap { $0.item.as(EnumDeclSyntax.self) }.first { $0.name.text == Self.name })
            let inserted = model.memberBlock.members.suffix(members.count).map { GeneratorDriverAgreementTests.tokens($0.decl) }
            let written = members.map { GeneratorDriverAgreementTests.tokens($0) }
            #expect(inserted == written, "\(GeneratorDriverAgreementTests.firstDifference(inserted, written))")
        }
    }
}
