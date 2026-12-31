import SwiftTLA
import SwiftTLAExport
import Testing
import UpstreamParity

struct StructuredCaseSemanticsTests {
    @Test("Pinned TLC accepts first-match CASE and rejects the same-typed value swap",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredTLCRetainsCaseOrder(swapped: Bool) throws {
        let name = swapped ? "OrderedCaseSwapped" : "OrderedCaseOriginal"
        let turn = try CheckedTurn(source: """
            @TLAModel struct \(name) {
                private(set) var result = 0
                @Action mutating func choose() throws {
                    try #when(result == 0)
                    result = result == 0 ? \(swapped ? 19 : 7) : result == 0 ? \(swapped ? 7 : 19) : 1 / result
                }
                @Invariant var AuthoredOutcome: Bool { result == 0 || result == 7 }
            }
            """, declaration: name)
        let outcome = try #require(TLAName("AuthoredOutcome"))
        let bundle = try turn.exported.comparisonBundle(checking: [outcome], checkDeadlock: false)
        let result = try pinnedTLCRun(bundle: bundle, id: swapped ? "case-values-swapped" : "case-first-match")
        if swapped {
            try #require(result.outcome == .safetyViolation, "\(result.output)")
            #expect(result.output.contains("Invariant AuthoredOutcome is violated"), "\(result.output)")
        } else {
            try #require(result.outcome == .completed, "\(result.output)")
            #expect(result.output.contains("2 distinct states found"), "\(result.output)")
        }
    }

    /// The arms are `result = 1 -> 7` and `result = 2 -> 19`. Nothing covers a start of 0.
    @Test("Pinned TLC takes the one matching arm and refuses a CASE that no arm matches and OTHER does not cover",
          .enabled(if: pinnedTLCIsInstalled), arguments: 0...2)
    func configuredTLCRejectsAnUnmatchedCase(start: Int) throws {
        let selected: Int? = [nil, 7, 19][start]
        // A Swift conditional always has a fallback. Use an independent TLA+ module
        // for the case where every arm misses and there is no OTHER.
        let allowed = selected.map { " \\/ result = \($0)" } ?? ""
        let source = """
            ---- MODULE CaseWithoutOther ----
            EXTENDS Integers
            VARIABLE result
            Init == result = \(start)
            Next == result < 3 /\\ result' = (CASE result = 1 -> 7 [] result = 2 -> 19)
            AuthoredOutcome == result = \(start)\(allowed)
            ====
            """
        let cfg = "INIT Init\nNEXT Next\nINVARIANT AuthoredOutcome\nCHECK_DEADLOCK FALSE\n"
        let run = try pinnedTLCRun(modules: [("CaseWithoutOther", source)], root: "CaseWithoutOther",
            cfg: cfg, id: "case-without-other-\(start)")
        let unmatched = "CASE with no conditions true."
        if selected == nil {
            // A violated invariant would mean that TLC found a successor. TLC must stop on the expression instead.
            guard case .failed = run.outcome else {
                Issue.record("TLC gave the unmatched CASE a value: \(run.outcome)\n\(run.output)")
                return
            }
            #expect(run.output.contains(unmatched), "\(run.output)")
        } else {
            try #require(run.outcome == .completed, "\(run.output)")
            #expect(run.output.contains("2 distinct states found"), "\(run.output)")
            #expect(!run.output.contains(unmatched), "\(run.output)")
        }
    }
}
