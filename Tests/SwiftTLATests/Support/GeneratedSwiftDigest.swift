import SwiftParser
import SwiftSyntax
import struct SwiftTLACheckedModel.Model
import enum SwiftTLAGateCore.Gate
import SwiftTLAModelExpansion
import Testing
@testable import SwiftTLACompiler

func generatedSwiftDigest(in members: [DeclSyntax]) throws -> String {
    try generatedSwiftIdentity(in: members).digest
}

func generatedSwiftIdentity(in members: [DeclSyntax]) throws -> (digest: String, build: ExprSyntax) {
    let witness = try #require(members.compactMap { $0.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_swiftTLAGeneratedSwift" })
    let getter = try #require(witness.accessorBlock?.getterBody)
    let returned = try #require(getter.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(TupleExprSyntax.self))
    let digest = try #require(returned.elements.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
    let build = try #require(returned.elements.dropFirst().first?.expression)
    return (digest, build)
}

/// Exercise the ordinary module import and the engine's full-target generation
/// on the same client. A dependency must affect both consumers independently.
struct DependencyIdentity: Equatable {
    let checked: Model
    let generated: String

    init(_ client: String, libraries: [String]) throws {
        let files = libraries.enumerated().map { (file: "Dependency\($0.offset).swift", source: $0.element) }
        let result = Gate.check(sources: [("Client.swift", "import Dependencies\n" + client)],
                                libraries: ["Dependencies": files])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        try #require(result.models.count == 1)
        let checked = try #require(result.models.first)
        self.checked = checked

        let sources = Dictionary(uniqueKeysWithValues: files.map { ($0.file, $0.source) } + [("Client.swift", client)])
        let target = try MacroExpansionHost.EngineTarget(names: Array(sources.keys)) { name in
            try MacroExpansionHost.parseEngineSource(try #require(sources[name]))
        }
        let generatedFiles = try target.expand(only: "Client.swift")
        let output = try #require(generatedFiles.first { $0.name == "Client.swift" })
        let declarations = Parser.parse(source: output.source).statements
        let owner = try #require(declarations.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == checked.name.swift })
        generated = try generatedSwiftDigest(in: owner.memberBlock.members.map(\.decl))
    }
}
