@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// The author reads a trace in Swift, so a message prints its values as the fields of a state do.
@Suite("A trace shows messages in Swift notation")
struct MessageTextTests {
    @Test("a request and an output show labels, numbers, strings, Bools and collections")
    func values() async throws {
        let report = try await #check(PostOffice.self, claims: \.nothingSorted, failing: \.nothingSorted)
        let text = report.description
        let request = #"take(number: 3, note: "fragile", urgent: true)"#
        let output = #"sorted(number: 3, note: "fragile", urgent: true, seen: [1, 2], order: [2, 1])"#
        #expect(text.contains("1. self.post ("), "\(text)")
        #expect(text.contains("desk.inputs waiting: [] → [\(request)]"), "\(text)")
        #expect(text.contains("queued self.\(request) → desk"), "\(text)")
        #expect(text.contains("in flight: self.\(request) → desk"), "\(text)")
        #expect(text.contains("desk.outputs waiting: [] → [\(output)]"), "\(text)")
        #expect(text.contains("for desk.\(output) → self"), "\(text)")
        #expect(text.contains("delivered desk.\(output) → self"), "\(text)")
        #expect(!text.contains("|->"), "\(text)")
    }

    @Test("the answer to an awaited call says which call returned and what")
    func answer() async throws {
        let text = try await #check(SingleCheckout.self, claims: \.nothingReserved, failing: \.nothingReserved).description
        #expect(text.contains("queued inventory.reserve returned true → self"), "\(text)")
        #expect(text.contains("inventory.outputs waiting: [] → [reserve returned true]"), "\(text)")
        #expect(!text.contains("_return_") && !text.contains("TRUE"), "\(text)")
    }
}
