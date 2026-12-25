@testable import GenericModelFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@Suite("A driver of one model, composed from the model and a generic mailbox")
struct BellDriverTests {
    @Test("the check finds every state counted by hand")
    func statesMatchTheHandCount() async throws {
        let report = try await #check(BellDriver.self)
        #expect(report.outcome == .held)
        // Counted by hand: rings 0...2 with faded 0...rings (6 pairs), each with the inbox empty or holding one ring.
        #expect(report.distinctStates == 12)
    }

    @Test("the app runs the driver")
    func runs() async throws {
        let driver = try await BellDriver.Machine.Actor()
        try await driver.send(.send(message: .ring))
        try await driver.send(.step)
        try await driver.send(.step)
        let model = try await driver.model
        #expect(model.bell.rings == 1 && model.bell.faded == 1 && model.inbox.messages.isEmpty)
    }
}
