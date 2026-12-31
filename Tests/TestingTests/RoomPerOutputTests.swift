@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// An owned call reserves room on a link for what its outputs really send, case by case. Charging every output for
/// the handler's dearest case asked a one-message link for room for two, so the step never ran and a false claim held.
@Suite("A call reserves room for what its outputs send")
struct RoomPerOutputTests {
    @Test("the holder's step runs on a link that holds one message")
    func theStepRuns() async throws {
        let report = try await #check(RoomPerOutputHolder.self, claims: \.neverCalled, failing: \.neverCalled)
        #expect(report.outcome == .violated("neverCalled"), "\(report)")
    }

    @Test("every state the step reaches is checked")
    func everyStateIsChecked() async throws {
        let report = try await #check(RoomPerOutputHolder.self, claims: \.atMostTwoCalls)
        #expect(report.trace == nil, "\(report)")
        #expect(report.distinctStates == 10, "\(report)")
    }

    @Test("a delivered step reserves the same one message")
    func theDeliveredStepRuns() async throws {
        let report = try await #check(RoomPerOutputTop.self, claims: \.neverKicked, failing: \.neverKicked)
        #expect(report.outcome == .violated("neverKicked"), "\(report)")
    }

    @Test("an output a member says again in its own handler is charged for its case")
    func twoLevelsRun() async throws {
        let report = try await #check(RoomTwoLevelHolder.self, claims: \.neverCalled, failing: \.neverCalled)
        #expect(report.outcome == .violated("neverCalled"), "\(report)")
    }

    @Test("two calls fit before the service takes a ping, two levels down")
    func twoLevelsFitTwice() async throws {
        let report = try await #check(RoomTwoLevelAckHolder.self, claims: \.noTwoCallsBeforeAnAck, failing: \.noTwoCallsBeforeAnAck)
        #expect(report.outcome == .violated("noTwoCallsBeforeAnAck"), "\(report)")
    }
}
