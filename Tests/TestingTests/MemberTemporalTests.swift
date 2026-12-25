@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// A linked member keeps its temporal claims: the holder's check makes them over its own runs. `MemberTemporalTLCTests`
/// compares both tills with TLC.
@Suite("A linked member keeps its temporal claims")
struct MemberTemporalTests {
    @Test("the kitchen calls every ticket the till sends it")
    func holds() async throws {
        let report = try await #check(CallingTill.self)
        #expect(report.claims["kitchen.everyTicketIsCalled"] == .held, "\(report)")
        #expect(report.claims["kitchen.callsBuzzerOne"] == .held, "\(report)")
        // The same till as `BuzzerTill`, so the same 28 states.
        #expect(report.distinctStates == 28)
    }

    @Test("a failure names the kitchen's claim and the buzzer it never calls")
    func names() async throws {
        // A linked member's claim cannot be named in `failing:` yet, so this checks every claim of the till.
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(StuckTill.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("StuckTill violated kitchen.everyTicketIsCalled[2].") }
        }
        #expect(report?.outcome == .violated("kitchen.everyTicketIsCalled"), "\(String(describing: report))")
        #expect(report?.violatedId == "2")
        // Buzzer 2's ticket goes round the rail, so the till's state space is smaller than `CallingTill`'s.
        #expect(report?.distinctStates == 17)
    }
}
