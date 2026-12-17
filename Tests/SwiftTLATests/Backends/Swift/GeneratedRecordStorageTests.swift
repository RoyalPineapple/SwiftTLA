import Foundation
import SwiftParser
import SwiftSyntax
import Testing

/// Every record has exactly one storage type: the author's struct, or for a record no author wrote a type for
/// (a PlusCal procedure frame, a ZSequences rotation, a checked record view), one struct named for its shape.
@Suite("Generated record storage")
struct GeneratedRecordStorageTests {
    /// The fixtures whose models once declared generated `NativeRecordN` structs, and the authored-storage fixture.
    private static let fixtures = [
        "AuthoredStorageFixtures.swift", "AuthoredStringFixtures.swift", "GuardedStepExecutionFixtures.swift", "ImportedModuleConfigurationFixtures.swift",
        "CheckedViewKindMismatchFixtures.swift",
    ]

    private static func models(in file: String) throws -> [any DeclGroupSyntax & NamedDeclSyntax] {
        let url = testSourceFile(file)
        let source = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        return source.statements.compactMap { item -> (any DeclGroupSyntax & NamedDeclSyntax)? in
            if let model = item.item.as(StructDeclSyntax.self) { return model }
            return item.item.as(EnumDeclSyntax.self)
        }.filter { $0.attributes.trimmedDescription.contains("@TLAModel") }
    }

    /// The stored field names of each struct declared in `source`.
    private static func structFields(in source: some SyntaxProtocol) -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for node in source.tokens(viewMode: .sourceAccurate) where node.tokenKind == .keyword(.struct) {
            guard let declaration = node.parent?.as(StructDeclSyntax.self) else { continue }
            let names = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
                .filter { !$0.modifiers.contains { $0.name.text == "static" } }
                .flatMap(\.bindings).compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text }
            result[declaration.name.text] = Set(names.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`")) })
        }
        return result
    }

    /// Every problem the scan of one fixture file finds.
    private static func problems(in file: String) throws -> [String] {
        let ordinalName = try Regex("NativeRecord[0-9]")
        let models = try models(in: file)
        var problems = models.isEmpty ? ["No models discovered in \(file)"] : []
        for model in models {
            let name = model.name.text
            let members = try generatedMemberSources(of: name, in: file)
            if members.isEmpty { problems.append("\(name) generates no members") }
            let authored = structFields(in: model).filter { !$0.value.isEmpty && $0.key != "State" && $0.key != name }
            for (member, source) in members {
                if source.firstMatch(of: ordinalName) != nil { problems.append("\(name).\(member) names an ordinal record") }
                let generated = structFields(in: Parser.parse(source: source))
                for (generatedName, fields) in generated where !fields.isEmpty {
                    for (authoredName, authoredFields) in authored where authoredFields == fields {
                        problems.append("\(name).\(generatedName) stores the authored record \(authoredName) a second time")
                    }
                }
            }
        }
        return problems
    }

    /// The scan compiles each model and parses its generated source. A debug build of the parser overflows a Swift
    /// Testing worker thread (512 KB on macOS) on that source, so the scan runs on the command-line generator's stack.
    @Test("No generated code declares a NativeRecord, and no authored record has a second, generated storage type",
          arguments: fixtures)
    func oneStoragePerRecord(file: String) async throws {
        let problems = try await onGeneratorStack { Result { try Self.problems(in: file) } }.get()
        #expect(problems.isEmpty, "\(problems.sorted().joined(separator: "; "))")
    }
}
