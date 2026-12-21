import Foundation
import Testing

struct ContinuationFamilyMutationTests {
    private typealias Family = ContinuationFamilyFixtures
    private typealias Oracle = ContinuationFamilyExpectations

    @Test("Pinned TLC rejects a legal wrong destination in the actual rendered accept action",
          .enabled(if: pinnedTLCIsInstalled))
    func wrongConfiguredContinuation() throws {
        let input = try seedCase()
        let turn = try CheckedTurn(source: input.source, declaration: input.modelName)
        let root = turn.bundle.tla
        let baseline = try ContinuationFamilyProbe.configured(input, turn: turn, id: "continuation-preserved")
        try #require(baseline.outcome == .completed, "\(baseline.output)")

        let original = #"position' = "finish""#
        let mutant = #"position' = "finished""#
        let accept = try turn.definition(turn.action("accept"))
        try #require(accept.contains(original), "Expected finish assignment inside the actual accept definition")
        try #require(root.components(separatedBy: original).count == 2, "Expected one actual finish assignment to position")
        let changed = root.replacingOccurrences(of: original, with: mutant)
        let result = try ContinuationFamilyProbe.configured(input, turn: turn, rootText: changed,
            id: "continuation-wrong-configured")
        try #require(result.outcome == .safetyViolation, "\(result.output)")
        try #require(result.output.contains("Invariant AuthoredContinuation is violated"), "\(result.output)")
        try #require(result.output.contains(#"position = "accept""#), "\(result.output)")
        print("Semantic probe · continuation-wrong-configured · seed=0x1107c011 · AuthoredContinuation rejects accept")
    }

    private func seedCase() throws -> Family.Case {
        try #require(Family.cases.first { $0.pendingTurns == 2 && $0.variant == .plain })
    }
}
