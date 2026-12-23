import Foundation
import SplitGenCore
import SwiftParser
import SwiftSyntax
import Testing

/// The tokens of a Swift file: comments and whitespace are trivia, so they do not count.
func tokens(_ text: String) -> [String] {
    Parser.parse(source: text).tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .endOfFile }.map(\.text)
}

func sources(in folder: URL) throws -> [SourceFile] {
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }.sorted()
    return try names.map { SourceFile(name: $0, text: try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)) }
}

func generatedFiles(_ folder: URL) throws -> [GeneratedFile] {
    let walls = SplitGen.generate(try sources(in: folder))
    let wall = try #require(walls.first)
    guard case .generated(let files) = wall.outcome else {
        Issue.record("refused: \(wall.outcome)")
        return []
    }
    return files
}

/// The outcome for the one wall of a holder `Holder` with `@Linked(capacity: 2) var m = M()`, around a model body.
func split(_ model: String, holderExtra: String = "", more: String = "") -> Wall.Outcome? {
    let source = """
    import SwiftTLA
    import SwiftTLAMacros

    @TLAModel
    struct M {
    \(model)
    }

    @TLAModel
    struct Holder {
        @Linked(capacity: 2) var m = M()
    \(holderExtra)
    }
    \(more)
    """
    return SplitGen.generate([SourceFile(name: "System.swift", text: source)]).first?.outcome
}

/// The generated file of that name, or a recorded issue.
func piece(_ outcome: Wall.Outcome?, _ name: String) -> String {
    guard case .generated(let files)? = outcome else {
        Issue.record("not generated: \(String(describing: outcome))")
        return ""
    }
    guard let file = files.first(where: { $0.name == name }) else {
        Issue.record("no \(name)")
        return ""
    }
    return file.text
}

/// The tokens of the struct named `name` in a file.
func structTokens(_ text: String, _ name: String) -> [String] {
    for item in Parser.parse(source: text).statements {
        if let decl = item.item.as(StructDeclSyntax.self), decl.name.text == name {
            return decl.tokens(viewMode: .sourceAccurate).map(\.text)
        }
    }
    return []
}

/// Compares the struct `name` in a generated file with the expected source of that struct.
func expectStruct(_ text: String, _ name: String, _ expected: String, sourceLocation: Testing.SourceLocation = #_sourceLocation) {
    #expect(structTokens(text, name) == tokens(expected), "generated:\n\(text)", sourceLocation: sourceLocation)
}
