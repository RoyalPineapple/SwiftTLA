import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct OutputGeneratedDigestTests {
    private static func expanded(model: StructDeclSyntax, output: String) throws -> (local: String, output: String) {
        let source = model.trimmedDescription + "\n\n" + output + "\n"
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext(sourceFiles: [file: .init(moduleName: "SwiftTLA", fullFilePath: "FiniteChime.swift")])
        let expansion = try MacroExpansionHost.expandEngineSource(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics)")
        let structs = Parser.parse(source: expansion).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        let owner = try #require(structs.first { $0.name.text == "FiniteChime" })
        let requests = try #require(structs.first { $0.name.text == "CountReplyRequests" })

        let members = owner.memberBlock.members.map(\.decl)
        let digest = try generatedSwiftDigest(in: members)
        let witness = try #require(members.compactMap { $0.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
            .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_swiftTLAGeneratedSwift" })
        let getter = try #require(witness.accessorBlock?.getterBody)
        let returned = try #require(getter.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(TupleExprSyntax.self))
        let build = try #require(returned.elements.dropFirst().first?.expression)
        // The local declaration does not see the sibling enum while expanding. The
        // runtime identity must consume that enum's actual generated digest.
        let buildTokens = build.tokens(viewMode: .sourceAccurate).map(\.text)
        #expect(Array(buildTokens.suffix(3)) == ["CountReplyRequests", ".", "_swiftTLAOutputDigest"])
        #expect(buildTokens.first == "_build")

        let identity = try #require(requests.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
            .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_swiftTLAOutputDigest" })
        let outputDigest = try #require(identity.accessorBlock?.getterBody?.first?.item.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
        return (digest, outputDigest)
    }

    @Test func siblingOutputDeclarationContributesToTheGeneratedIdentity() throws {
        let fixture = packageRoot().appendingPathComponent("Tests/TestingTests/LinkedReductionFixtures.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let declarations = Parser.parse(source: source).statements
        let model = try #require(declarations.compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == "FiniteChime" })
        let reply = try #require(declarations.compactMap { $0.item.as(EnumDeclSyntax.self) }.first { $0.name.text == "CountReply" })
        let original = reply.trimmedDescription
        // The added case has no handler to update. FiniteChime can still send its
        // counted output with exactly the same authored declaration and body.
        let changed = original.replacingOccurrences(of: "case counted(value: Int)", with: "case counted(value: Int); case silenced")
        try #require(changed != original)
        let first = try Self.expanded(model: model, output: original)
        let second = try Self.expanded(model: model, output: changed)
        #expect(first.local == second.local)
        #expect(first.output.count == 64)
        #expect(second.output.count == 64)
        #expect(first.output != second.output)
    }
}
