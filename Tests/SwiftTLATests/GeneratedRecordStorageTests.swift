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

    private func models(in file: String, relativeTo testFile: String = #filePath) throws -> [EnumDeclSyntax] {
        let url = URL(fileURLWithPath: testFile).deletingLastPathComponent().appendingPathComponent(file)
        return Parser.parse(source: try String(contentsOf: url, encoding: .utf8)).statements
            .compactMap { $0.item.as(EnumDeclSyntax.self) }
            .filter { $0.attributes.trimmedDescription.contains("@TLAModel") }
    }

    /// The stored field names of each struct declared in `source`.
    private func structFields(in source: some SyntaxProtocol) -> [String: Set<String>] {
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

    @Test("No generated code declares a NativeRecord, and no authored record has a second, generated storage type")
    func oneStoragePerRecord() throws {
        let ordinalName = try Regex("NativeRecord[0-9]")
        for file in Self.fixtures {
            for model in try models(in: file) {
                let name = model.name.text
                let members = try generatedMemberSources(of: name, in: file)
                #expect(!members.isEmpty, "\(name) generates no members")
                let authored = structFields(in: model).filter { !$0.value.isEmpty && $0.key != "State" }
                for (member, source) in members {
                    #expect(source.firstMatch(of: ordinalName) == nil, "\(name).\(member) names an ordinal record")
                    let generated = structFields(in: Parser.parse(source: source))
                    for (generatedName, fields) in generated where !fields.isEmpty {
                        for (authoredName, authoredFields) in authored where authoredFields == fields {
                            Issue.record("\(name).\(generatedName) stores the authored record \(authoredName) a second time")
                        }
                    }
                }
            }
        }
    }
}
