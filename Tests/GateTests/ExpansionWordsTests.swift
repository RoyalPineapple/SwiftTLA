import Foundation
import SwiftTLAGateCore
import Testing

/// The code a SwiftTLA macro writes into the gated module calls members on types from other modules
/// (`_loaded.get()` on a `Result`), so an extension there may not declare a member by one of those names either.
/// The gate's table of them holds exactly the names the macro implementations write.
struct ExpansionWordsTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func theTableHoldsExactlyTheNamesTheMacrosWrite() throws {
        var words: Set<String> = [], labels: Set<String> = []
        for directory in ExpansionWords.sources {
            let base = Self.root.appendingPathComponent(directory)
            let files = try #require(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let names = ExpansionWords.names(in: try String(contentsOf: file, encoding: .utf8))
                words.formUnion(names.words)
                labels.formUnion(names.labels)
            }
        }
        #expect(words.contains("get"), "The reader missed `_loaded.get()`.")
        func difference(_ table: Set<String>, _ found: Set<String>, _ name: String) -> String {
            let missing = found.subtracting(table).sorted().map { "\"\($0)\"" }.joined(separator: ", ")
            let stale = table.subtracting(found).sorted().map { "\"\($0)\"" }.joined(separator: ", ")
            return "Add to ExpansionWords.\(name): \(missing). Remove: \(stale)."
        }
        #expect(words == ExpansionWords.words, "\(difference(ExpansionWords.words, words, "words"))")
        #expect(labels == ExpansionWords.labels, "\(difference(ExpansionWords.labels, labels, "labels"))")
    }
}
