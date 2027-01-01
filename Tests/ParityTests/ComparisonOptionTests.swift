import SwiftTLA
import Testing
@testable import UpstreamParity

struct ComparisonOptionTests {
    private let source = """
        @TLAModel struct Choice {
            enum Member: CaseIterable { case a, b }
            private(set) var chosen = false
            @TLAName("MemberSymmetry") @Symmetry var group: Set<Member> { Set(Member.allCases) }
            @TLAName("IsChosen") @StateView var observed: Bool { chosen }
            @Fair @Action mutating func choose() { chosen = true }
            @Fair(.each) @Action mutating func skip(urgent: Bool) {}
            @TLAName("Progress") @Fairness var required: FairnessRule<Action> { .excluding([.skip]) }
        }
        """

    @Test func actionLabelsKeepTheirSourceIdentityAfterEscaping() throws {
        let run = try CheckedGraphSpecification(source: """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func WF_count() { count = 1 }
                @Action mutating func _WF_count() { count = 2 }
                @Action mutating func TRUE() { count = 3 }
                @TLAName("Next") @Action mutating func finish() { count = 4 }
            }
            """, file: "Counter.swift", declaration: "Counter")
        #expect(run.actions.map(\.sourceName) == ["WF_count", "_WF_count", "TRUE", "Next"])
        #expect(run.actions.map(\.emittedBaseName) == ["_WF_count__2", "_WF_count", "TRUE__2", "Next"])
        for (index, action) in run.actions.enumerated() {
            #expect(run.tlaBundle.tla.contains("\(action.emittedBaseName) == count' = \(index + 1)\n"))
            #expect(action.renderedName == action.emittedBaseName)
        }
    }

    @Test func independentSearchesKeepTheViewAndActivateOnlyRequestedReductions() throws {
        let run = try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice",
            symmetry: "SymmMemberSymmetry", view: "observed", profile: "Progress")
        #expect(run.tlaBundle.cfg.contains("SPECIFICATION Progress\n"))
        #expect(run.tlaBundle.cfg.contains("VIEW IsChosen\n"))
        #expect(run.tlaBundle.cfg.contains("SYMMETRY MemberSymmetry\n"))
        let graph = try run.tlaBundle(checking: [], checkDeadlock: false, symmetryReduction: .disabled, behavior: nil)
        #expect(graph.cfg.contains("SPECIFICATION Progress\n"))
        #expect(graph.cfg.contains("VIEW IsChosen\n"))
        #expect(!graph.cfg.contains("SYMMETRY "))
        let safety = try run.tlaBundle(checking: [], checkDeadlock: false,
            symmetryReduction: .enabled(maximumPermutationCount: 2), behavior: .initialAndNext)
        #expect(safety.cfg.contains("INIT Init\nNEXT Next\n"))
        #expect(safety.cfg.contains("VIEW IsChosen\n"))
        #expect(safety.cfg.contains("SYMMETRY MemberSymmetry\n"))
    }

    @Test func aMissingOptionNeverSelectsAnotherDeclaration() {
        #expect(throws: EvidenceFormatError.self) {
            try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice", symmetry: "SymmUnknown")
        }
        #expect(throws: EvidenceFormatError.self) {
            try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice", view: "chosen")
        }
        #expect(throws: EvidenceFormatError.self) {
            try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice", profile: "Unknown")
        }
    }
}

extension ComparisonOptionTests {
    @Test func actionsUseTheMembersOfNamedRangesAndArrays() throws {
        let source = """
            @TLAModel struct Input {
                private static let ballots = 1...2
                private static let words = ["go", "go", "wait"]
                private(set) var chosen = 0
                @Action mutating func vote(@In(Self.ballots) number: Int, @In(Self.words) word: String) {
                    if word == "go" { chosen = number }
                }
            }
            """
        let run = try CheckedGraphSpecification(source: source, file: "Input.swift", declaration: "Input")
        #expect(run.actions.map(\.arguments) == [
            [.int(1), .string("go")], [.int(1), .string("wait")],
            [.int(2), .string("go")], [.int(2), .string("wait")]
        ])
    }
}

extension ComparisonOptionTests {
    @Test func configuredSetsAndBoundedSequencesSupplyEachCallExactlyOnce() throws {
        let source = #"""
            @TLAModel struct Inputs {
                struct Batch: Hashable { let elems: [Int] }
                private(set) var chosen = 0
                var seats: Range<Int> { 1..<2 + 1 }
                var available: Set<Int> { Set(seats).subtracting([1]).union([3]) }
                var subsets: Set<Set<Int>> { Set.all(subsetsOf: available) }
                var batches: Set<Batch> { Set(Array.all(of: available, counts: 1...2).map { Batch(elems: $0) }) }
                @Action mutating func choose(@In(\Self.seats) seat: Int) { chosen = seat }
                @Action mutating func take(@In(\Self.subsets) group: Set<Int>) { chosen = group.count }
                @Action mutating func send(@In(\Self.batches) batch: Batch) { chosen = batch.elems.count }
            }
            """#
        let run = try CheckedGraphSpecification(source: source, file: "Inputs.swift", declaration: "Inputs")
        func inputs(_ name: String) -> [TLAValue] {
            run.actions.filter { $0.sourceName == name }.flatMap(\.arguments)
        }
        #expect(inputs("choose") == [.int(1), .int(2)])
        let subsets = inputs("take")
        #expect(subsets.count == 4)
        #expect(Set(subsets) == [.set([]), .set([.int(2)]), .set([.int(3)]), .set([.int(2), .int(3)])])
        let batches = inputs("send")
        let words = [[2], [3], [2, 2], [2, 3], [3, 2], [3, 3]]
        let expected = words.map { TLAValue.record(["elems": .tuple($0.map(TLAValue.int))]) }
        #expect(batches.count == 6)
        #expect(Set(batches) == Set(expected))
    }

    @Test func aComputedPopulationCannotLoseAllItsActionLabels() {
        let source = """
            @TLAModel struct Filtered {
                private static let numbers = [1, 2, 3]
                private(set) var chosen = 0
                @Action mutating func choose(@In(Self.numbers.filter { n in n > 1 }) number: Int) { chosen = number }
            }
            """
        #expect(throws: EvidenceFormatError.invalidField(record: "number", field: "finite action domain")) {
            try CheckedGraphSpecification(source: source, file: "Filtered.swift", declaration: "Filtered")
        }
    }
}
