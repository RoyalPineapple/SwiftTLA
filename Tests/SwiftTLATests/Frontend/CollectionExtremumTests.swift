import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// `xs.min()!` and `xs.max()!` on Ints read as the CHOOSE that `#choose(from:) { test }` writes for the least or
/// greatest member, so the export does not change when a model trades one spelling for the other. `xs.min()` alone is
/// an Optional, which a model value cannot be. An array literal given to a Set's algebra is a Set of the receiver's type.
@Suite("min()! and max()! read as the CHOOSE of the least or greatest Int")
struct CollectionExtremumTests {
    private static let fixture = "CollectionExtremumFixtures.swift"

    private static func source(_ statement: String) -> String {
        """
        @TLAModel struct Extremes {
            private(set) var members: Set<Int> = [2, 5, 9]
            private(set) var list: [Int] = [7, 3, 8]
            private(set) var chosen = 0
            @TLAName("Pick") @Action mutating func pick() {
                \(statement)
            }
        }
        """
    }

    /// The `Pick` definition with each binder renamed by its first appearance, so two spellings that differ only in
    /// the names of bound variables give the same text.
    private static func pick(_ statement: String) throws -> String {
        let module = try CompiledModel(source: source(statement), declarationNamed: "Extremes").render().tlaBundle.root.tla
        let line = try #require(module.split(separator: "\n").first { $0.hasPrefix("Pick ==") })
        let binder = try Regex(#"__binder_(?:[0-9]+_)*[esm][0-9]+(?:_[0-9]+)?|\bleastCandidate\b|\bleastOther\b"#)
        let text = String(line)
        var names: [String: Int] = [:]
        return text.replacing(binder) { match in
            let name = String(text[match.range])
            let ordinal = names[name] ?? names.count
            names[name] = ordinal
            return "bound\(ordinal)"
        }
    }

    @Test("min()! and max()! export the text of the #choose spelling", arguments: [
        ("chosen = members.min()!",
         "chosen = #choose(from: members) { leastCandidate in members.allSatisfy { leastOther in leastCandidate <= leastOther } }"),
        ("chosen = members.max()!",
         "chosen = #choose(from: members) { leastCandidate in members.allSatisfy { leastOther in leastCandidate >= leastOther } }"),
        ("chosen = (1...4).max()!",
         "chosen = #choose(from: 1...4) { leastCandidate in (1...4).allSatisfy { leastOther in leastCandidate >= leastOther } }"),
        ("chosen = list.min()!",
         "chosen = #choose(from: Set(list)) { leastCandidate in Set(list).allSatisfy { leastOther in leastCandidate <= leastOther } }")
    ])
    func exportsTheChooseSpelling(extremum: String, choose: String) throws {
        let read = try Self.pick(extremum)
        let written = try Self.pick(choose)
        #expect(read.contains("CHOOSE"), "\(read)")
        #expect(read == written)
    }

    @Test("An array literal given to a Set's algebra exports as a set", arguments: [
        ("chosen = members.subtracting([2]).count", "2"),
        ("chosen = members.intersection([2, 9]).count", "2, 9"),
        ("chosen = members.isSubset(of: [2, 5, 9]) ? 1 : 0", "2, 5, 9"),
        ("chosen = members.union([4]).count", "4")
    ])
    func readsArrayLiteralAsSet(statement: String, elements: String) throws {
        let read = try Self.pick(statement)
        #expect(read.contains("{\(elements)}"), "\(read)")
        #expect(!read.contains("<<\(elements)>>"), "\(read)")
    }

    @Test("min() and max() without ! are an error that names the accepted form", arguments: [
        ("chosen = members.min() ?? 0", "members.min()", "members.min()!", "min"),
        ("chosen = list.max() ?? 0", "list.max()", "list.max()!", "max")
    ])
    func rejectsOptionalExtremum(statement: String, call: String, accepted: String, name: String) throws {
        do {
            _ = try CompiledModel(source: Self.source(statement), declarationNamed: "Extremes")
            Issue.record("Accepted \(statement)")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "`\(name)()` gives an Optional, which a model value cannot be. Write `\(accepted)`.",
                "\(diagnostic)")
            #expect(diagnostic.source == call)
            #expect(diagnostic.expected == accepted)
        }
    }

    @Test("The checked graph has the hand-counted states and keeps every invariant")
    func checkedGraphMatchesTheHandCount() throws {
        _ = try compiledFixture(CollectionExtremes.self, in: Self.fixture)
        let graph = try CollectionExtremes.Machine.ValidationScenario.run(
            "extremes", checking: Set(CollectionExtremes.Machine.Property.allCases)).explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.states.count == 9)
        #expect(graph.transitions.values.map(\.count).reduce(0, +) == 14)
    }
}
