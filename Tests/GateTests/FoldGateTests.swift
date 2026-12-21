import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct FoldGateTests {
    private func exported(_ source: String) throws -> String {
        let result = Gate.check(source: source, file: "Folds.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported().tla
    }

    @Test func mapSumRequiresEveryRequestedKeyAndCountsEqualValuesSeparately() throws {
        let source = """
            @TLAModel struct Totals {
                private(set) var marks = TotalMap(keys: [1, 2], repeating: 4)
                private(set) var scores = [1: 4, 2: 4]
                @Invariant var added: Bool { sum(marks, over: [1, 2]) == 8 }
                @Invariant var absent: Bool { SwiftTLA.sum(scores, over: [3]) == 0 }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("RECURSIVE SwiftMapSum(_, _, _)"))
        #expect(tla.contains("SwiftMapSum(d, s \\ {k}, n + d[k])"))
        #expect(tla.contains("IF n < 0 THEN d[i] > 0 ELSE d[i] < 0"))
        #expect(tla.contains("added_defined == {1, 2} \\subseteq DOMAIN marks"))
        #expect(tla.contains("absent_defined == {3} \\subseteq DOMAIN scores"))
    }

    @Test func rightFoldsKeepTheSeedAndCombineEachOccurrence() throws {
        let source = """
            @TLAModel struct Bits {
                private(set) var factors = [2, 2, 2]
                @Invariant var product: Bool { factors.foldRight(1) { factor, total in factor * total } == 8 }
                @Invariant var added: Bool { factors.foldRight(3) { $0 + $1 } == 9 }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("LET total == SwiftSequenceFold0(SubSeq(items, 2, Len(items)), seed) IN factor * total"))
        #expect(tla.contains("LET each2 == SwiftSequenceFold1(SubSeq(items, 2, Len(items)), seed) IN each + each2"))
        #expect(tla.contains("SwiftSequenceFold0(factors, 1) = 8"))
        #expect(tla.contains("SwiftSequenceFold1(factors, 3) = 9"))
    }

    @Test func leftFoldCarriesTheLocalThatShadowsAFieldThroughRecursion() throws {
        let source = """
            @TLAModel struct Digits {
                private(set) var base = 2
                private(set) var number = 0
                @Action mutating func read() {
                    let base = 10
                    number = [1, 2].reduce(0) { n, digit in n * base + digit }
                }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("SwiftSequenceFold0(SubSeq(items, 2, Len(items)), seed, captured0)"))
        #expect(tla.contains("n * captured0 + digit"))
        #expect(!tla.contains("n * base + digit"))
    }

    @Test(arguments: [
        "sum(TotalMap(keys: [1], repeating: false), over: [1])",
        "sum([1: 2], over: [false])",
        "[1, 2].foldRight(0) { $0 + $0 }",
        "[1, 2].foldRight(0) { [other = 3] x, y in x + y }",
        "[1, 2].foldRight(0) { x, y in x + y + 1 }",
        "[1, 2].reduce(0) { n, digit in n * unknown + digit }",
        "[1, 2].reduce(0) { n, digit in n == digit }",
        "[true].foldRight(1) { $0 * $1 }"
    ])
    func unknownCombinationsAreRefused(expression: String) {
        let source = "@TLAModel struct Rejected { private(set) var total = \(expression) }"
        let result = Gate.check(source: source, file: "Rejected.swift")
        #expect(!result.diagnostics.isEmpty)
        #expect(result.models.isEmpty)
    }
}
