@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// A linked member that holds a linked member of its own, three models deep.
struct NestedLinkedProcessTests {
    /// The kitchen holds a linked truck, so it takes a message only between its runs. While its cooking process can
    /// step, the till's second order waits for it. That is not a refusal: `NoUnacceptedMessage` used to fail there.
    @Test("A message waits while a linked member with members is in the middle of a run")
    func busyReceiverWaits() async throws {
        let report = try await #check(NestedAcceptingTill.self)
        #expect(!report.description.contains("violated"), "\(report)")
    }

    @Test("The second quiet request cannot bypass the full nested link")
    func roomAtDelivery() async throws {
        let report = try await #check(RoomAtDelivery.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 6)
        #expect(report.transitions == 7)
        #expect(report.claims["NoUnacceptedMessage"] == .held)
        #expect(report.claims["relay.NoUnacceptedMessage"] == .held)
    }
}
