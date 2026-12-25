@testable import GenericModelFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
#if canImport(os)
import os
#else
import Synchronization
#endif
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

    /// The app's scheduler: it picks the oldest ready turn, and records what it was asked. A class with state, as the
    /// runtime's order is.
    final class OldestFirst: BellDriver.Services, Sendable {
        #if canImport(os)
        private let asked = OSAllocatedUnfairLock(initialState: [[Int]]())
        #else
        private let asked = Mutex<[[Int]]>([])
        #endif
        func next(of ready: [Int]) -> Int {
            asked.withLock { $0.append(ready) }
            return ready.min() ?? 0
        }
        var questions: [[Int]] { asked.withLock { $0 } }
    }

    @Test("the app asks its scheduler, once per step, with the turns that can run")
    func runs() async throws {
        let scheduler = OldestFirst()
        let driver = try await BellDriver.Machine.Actor(services: scheduler)
        try await driver.send(.send(message: .ring))
        try await driver.send(.step)
        try await driver.send(.step)
        let model = try await driver.model
        #expect(model.bell.rings == 1 && model.bell.faded == 1 && model.inbox.messages.isEmpty)
        #expect(scheduler.questions == [[1], [2]])
    }
}
