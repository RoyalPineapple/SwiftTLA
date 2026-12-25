@testable import GenericModelFixtures
import SwiftTLA
import SwiftTLAMacros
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
    @Test("the check finds every state counted by hand")
    func statesMatchTheHandCount() async throws {
        let empty = try await #check(Mailbox<TwoMessages>.self, configuration: .init(capacity: 0))
        #expect(empty.outcome == .held && empty.distinctStates == mailboxStates(capacity: 0, values: 2))
        let one = try await #check(Mailbox<TwoMessages>.self, configuration: .init(capacity: 1))
        #expect(one.outcome == .held && one.distinctStates == mailboxStates(capacity: 1, values: 2))
        let three = try await #check(Mailbox<TwoMessages>.self, configuration: .init(capacity: 3))
        #expect(three.outcome == .held && three.distinctStates == mailboxStates(capacity: 3, values: 2))
    }

    @Test("the report says the result is bounded by the stand-in's values")
    func boundedByTheStandIn() async throws {
        let report = try await #check(Mailbox<TwoMessages>.self, configuration: .init(capacity: 3))
        #expect(report.typeParameters == ["Message": 2])
        #expect(report.bounds == ["2 distinct Message values"])
    }
}

@Suite("A model holding a generic mailbox")
struct OrderDeskTests {
    @Test("the check finds every state counted by hand")
    func statesMatchTheHandCount() async throws {
        let report = try await #check(OrderDesk.self)
        #expect(report.outcome == .held)
        // The desk treats soup and salad alike, so the check keeps one state for each pair that swapping them makes.
        let searches = try #require(report.swappedSearches)
        #expect(searches.count == 1)
        let search = try #require(searches.first)
        #expect(Set(search.swapped) == ["soup", "salad"])
        // Counted by hand: any orders waiting, at most two, beside any dishes served, at most three, each of two
        // dishes. A swap pairs every state with another, except the one with nothing ordered or served.
        let states = mailboxStates(capacity: 2, values: 2) * mailboxStates(capacity: 3, values: 2)
        #expect(states == 105)
        #expect(search.states == (states + 1) / 2)
        // Dish is the desk's own type, not a stand-in: the check is exhaustive.
        #expect(report.bounds.isEmpty)
    }

    @Test("the app runs the desk with its mailbox specialized for dishes")
    func runs() async throws {
        let desk = try await OrderDesk.Machine.Actor()
        try await desk.send(.order(dish: .soup))
        try await desk.send(.order(dish: .salad))
        await #expect(throws: (any Error).self) { try await desk.send(.order(dish: .soup)) }
        try await desk.send(.serve)
        let model = try await desk.model
        #expect(model.served == [.soup])
        #expect(model.orders.messages == [.salad])
    }
}
