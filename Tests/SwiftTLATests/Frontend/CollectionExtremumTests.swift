import Testing
import SwiftTLAGateCore
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// For a nonempty collection, the only member satisfying the extremum predicate is
/// the extremum itself. Check both the direct operator and the explicit predicate.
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

    private static func pick(_ statement: String) throws -> String {
        try CheckedTurn(source: source(statement), declaration: "Extremes").definition("Pick")
    }

    @Test("The direct operator and an explicit choice select the same extremum", arguments: [
        ("members", "members", "members", "min", "<="),
        ("members", "members", "members", "max", ">="),
        ("(1...4)", "1...4", "1..4", "max", ">="),
        ("list", "Set(list)", #"{list[i] : i \in DOMAIN list}"#, "min", "<=")
    ])
    func exportsTheChooseSpelling(input: String, candidates: String, domain: String, method: String, comparison: String) throws {
        let direct = try CheckedTurn(source: Self.source("chosen = \(input).\(method)()!"), declaration: "Extremes")
        let choose = """
            chosen = #choose(from: \(candidates)) { leastCandidate in
                \(candidates == "1...4" ? "(1...4)" : candidates).allSatisfy { leastOther in leastCandidate \(comparison) leastOther }
            }
            """
        let written = try CheckedTurn(source: Self.source(choose), declaration: "Extremes")
        let operation = method == "min" ? "SwiftMin" : "SwiftMax"
        #expect(try direct.definition(operation) == "CHOOSE x \\in s : \\A y \\in s : x \(comparison) y")
        #expect(try direct.definition("Pick").contains("chosen' = \(operation)(\(domain))"))
        let matches = "{leastCandidate \\in \(domain) : \\A leastOther \\in \(domain) : leastCandidate \(comparison) leastOther}"
        #expect(try written.definition("Pick").contains("chosen' = SwiftMin(\(matches))"))
        #expect(try written.definition("SwiftMin") == #"CHOOSE x \in s : \A y \in s : x <= y"#)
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

    @Test("min() and max() unwrapped with ?? are refused at the call, naming the accepted form", arguments: [
        ("chosen = members.min() ?? 0", "members.min()", "members.min()!", "min"),
        ("chosen = list.max() ?? 0", "list.max()", "list.max()!", "max")
    ])
    func rejectsOptionalExtremum(statement: String, call: String, accepted: String, name: String) throws {
        let source = Self.source(statement)
        let start = try #require(source.range(of: call)).lowerBound
        let span = source[..<start].utf8.count..<(source[..<start].utf8.count + call.utf8.count)
        let result = Gate.check(source: source, file: "Extremes.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains {
            $0.message == "`\(name)()` gives an Optional, which a model value cannot be. Write `\(accepted)`."
                && $0.span.utf8 == span
        }, "\(result.diagnostics)")
    }

    @Test("The checked graph has the hand-counted states and keeps every invariant")
    func checkedGraphMatchesTheHandCount() throws {
        _ = try compiledFixture(CollectionExtremes.self, in: Self.fixture)
        let graph = try CheckRequest<CollectionExtremes>(
            "extremes", checking: Set(CollectionExtremes.Property.allCases)).explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.states.count == 9)
        #expect(graph.transitions.values.map(\.count).reduce(0, +) == 14)
    }

    @Test("Swift's min, max and abs on Ints read as the IF the same Swift spells, with the hand-counted states")
    func standardIntFunctionsMatchTheHandCount() throws {
        _ = try compiledFixture(StandardIntFunctions.self, in: Self.fixture)
        let graph = try CheckRequest<StandardIntFunctions>(
            "standard", checking: Set(StandardIntFunctions.Property.allCases)).explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.states.count == 3)
        #expect(graph.transitions.values.map(\.count).reduce(0, +) == 6)
    }
}
