import GenericModelFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// A stand-in for any message type: two values that are equal only to themselves.
enum TwoMessages: String, TLAKey, CaseIterable {
    case first, second
}

/// The states of a mailbox of `capacity` over `values` messages, counted by hand: every sequence of at most
/// `capacity` messages, `values^0 + values^1 + ... + values^capacity`.
func mailboxStates(capacity: Int, values: Int) -> Int {
    (0...capacity).reduce(0) { total, length in total + (0..<length).reduce(1) { product, _ in product * values } }
}

@Suite("A generic mailbox, checked with a stand-in message type")
struct MailboxTests {
    @Test("the check finds every state counted by hand", arguments: 0...3)
    func statesMatchTheHandCount(capacity: Int) async throws {
        let report = try await #check(Mailbox<TwoMessages>.self, configuration: .init(capacity: capacity))
        #expect(report.outcome == .held)
        #expect(report.distinctStates == mailboxStates(capacity: capacity, values: 2))
    }
}
