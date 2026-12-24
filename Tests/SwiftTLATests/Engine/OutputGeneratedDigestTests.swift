import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct OutputGeneratedDigestTests {
    private static func expanded(model: String) throws -> (local: String, output: String) {
        let file = Parser.parse(source: model + "\n")
        let context = BasicMacroExpansionContext(sourceFiles: [file: .init(moduleName: "SwiftTLA", fullFilePath: "FiniteChime.swift")])
        let expansion = try MacroExpansionHost.expandEngineSource(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics)")
        let structs = Parser.parse(source: expansion).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        let owner = try #require(structs.first { $0.name.text == "FiniteChime" })
        let requests = try #require(owner.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "OutputRequests" })

        let (digest, build) = try generatedSwiftIdentity(in: owner.memberBlock.members.map(\.decl))
        // The model's identity consumes the generated digest of its nested @Outputs enum.
        let buildTokens = build.tokens(viewMode: .sourceAccurate).map(\.text)
        #expect(Array(buildTokens.suffix(3)) == ["OutputRequests", ".", "_swiftTLAOutputDigest"])
        #expect(buildTokens.first == "_build")

        let identity = try #require(requests.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
            .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_swiftTLAOutputDigest" })
        let outputDigest = try #require(identity.accessorBlock?.getterBody?.first?.item.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
        return (digest, outputDigest)
    }

    @Test func theOutputDeclarationContributesToTheGeneratedIdentity() throws {
        let fixture = packageRoot().appendingPathComponent("Tests/CheckFixtures/LinkedReductionFixtures.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let declarations = Parser.parse(source: source).statements
        let model = try #require(declarations.compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == "FiniteChime" })
        let original = model.trimmedDescription
        // The added case has no handler to update. FiniteChime can still send its
        // counted output with exactly the same body.
        let changed = original.replacingOccurrences(of: "case counted(value: Int)", with: "case counted(value: Int); case silenced")
        try #require(changed != original)
        let first = try Self.expanded(model: original)
        let second = try Self.expanded(model: changed)
        #expect(first.output.count == 64)
        #expect(second.output.count == 64)
        #expect(first.output != second.output)
    }
}
