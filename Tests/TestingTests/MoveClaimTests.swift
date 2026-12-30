@testable import CheckFixtures
import ModelRunSupport
import SwiftTLATesting
import Testing

/// An `@Invariant` that reads `previous` is asked on every move that changes the state, with `previous` the model before
/// the move.
@Suite("An @Invariant that reads previous is checked on every move")
struct MoveClaimTests {
    @Test("a counter that only goes up keeps its order, even when it skips a number")
    func orderHolds() async throws {
        let report = try await #check(SkippingCounter.self, claims: \.servesCustomersInOrder)
        #expect(report.outcome == .held)
    }

    @Test("a counter that starts again breaks the order on that move")
    func restartBreaksOrder() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(RestartingCounter.self, claims: \.servesCustomersInOrder)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RestartingCounter violated servesCustomersInOrder") }
        }
        #expect(report?.outcome == .violated("servesCustomersInOrder"))
    }

    @Test("a move that changes nothing is not asked about: the claim is about moves that change the state")
    func unchangedMoveIsSkipped() async throws {
        let report = try await #check(AddingTally.self, claims: \.addsOne)
        #expect(report.outcome == .held)
    }

    #if os(macOS) || os(Linux)
    @Test func directReadHasNoMoveSource() async {
        expectTrap(.previous, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let counter = SkippingCounter()
            atTrap { counter.servesCustomersInOrder }
        })
    }
    #endif
}
