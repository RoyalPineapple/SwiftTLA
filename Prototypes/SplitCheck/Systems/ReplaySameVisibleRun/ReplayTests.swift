import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS5: the piece's run replays on the full system as a visible run, but the claim holds there. Replay must
/// end where the full system breaks the same claim on real states, so the finding is not reported; the full check
/// decides (held).
@Test func visibleRunReplaysButClaimHolds() async throws {
    let piece = try #require(await PieceCheck.quietly("SenderWithFreeTaker") { try await #check(SenderWithFreeTaker.self) })
    #expect(piece.verdict(of: "taker.sentTwiceTakenOnce") == .violated)
    let trace = try #require(try piece.counterexample(for: "taker.sentTwiceTakenOnce")
        ?? shortestCounterexample(to: "taker.sentTwiceTakenOnce", from: SenderWithFreeTaker.Machine.initialMachines())?
            .map(\.fields))
    // What the sender's side sees: its own fields and the wall's queues (a4's `hist`).
    let visible = Projection(names: ["sent", "acks", "taker.inputs waiting", "taker.outputs waiting"])
    let full = try Sender.Machine.initialMachines()
    let seen = try replay(trace, projectedOnto: visible, in: full, goal: .visibleRunOnly)
    let breaks = try replay(trace, projectedOnto: visible, in: full, goal: .breaks("taker.sentTwiceTakenOnce"))
    print("SS5 trace \(trace.count) states; visible run: \(seen); claim breaks: \(breaks)")
    guard case .found = seen else {
        Issue.record("the visible run should replay on the full system, got \(seen)")
        return
    }
    #expect(breaks == .notFound(statesSearched: breaks.statesSearched))
    let fullCheck = try #require(await PieceCheck.quietly("Sender") { try await #check(Sender.self) })
    #expect(fullCheck.verdict(of: "taker.sentTwiceTakenOnce") == .held)
}
