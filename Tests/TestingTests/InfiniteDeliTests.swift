import GateRecordFixtures
import SwiftTLATesting
import Testing

/// The deli of the README and the guide's "What's true over time". Each expectation is worked out by hand from the
/// model, and the guide quotes the reports these tests print.
@Suite("The Infinite Deli")
struct InfiniteDeliTests {
    private static func violates(_ name: String, check: () async throws -> CheckReport) async throws -> CheckReport? {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await check()
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("violated \(name)") }
        }
        #expect(report?.outcome == .violated(name))
        return report
    }

    @Test("at closing time everyone eats, in order, and the staff get a break")
    func closingTime() async throws {
        let report = try await #check(Deli.self)
        print(report)
        #expect(report.outcome == .held)
    }

    @Test("a counter that skips a number keeps the order and leaves one customer hungry")
    func skippedNumber() async throws {
        let order = try await #check(SkippingDeli.self, claims: \.servesCustomersInOrder)
        #expect(order.outcome == .held)
        let report = try await Self.violates("everyoneEats") {
            try await #check(SkippingDeli.self, claims: \.everyoneEats)
        }
        #expect(report?.violatedId == "ann")
        print(report.map(String.init(describing:)) ?? "")
    }

    @Test("in the deli that never closes, serving whoever shouts starves someone")
    func shouting() async throws {
        let report = try await Self.violates("everyoneEats") {
            try await #check(ShoutingInfiniteDeli.self, claims: \.everyoneEats)
        }
        #expect(report?.violatedId == "ann")
        print(report.map(String.init(describing:)) ?? "")
    }

    @Test("in the deli that never closes, the line feeds everyone, and the line never empties")
    func takeANumber() async throws {
        let eats = try await #check(InfiniteDeli.self, claims: \.everyoneEats)
        #expect(eats.outcome == .held)
        let report = try await Self.violates("staffGetABreak") {
            try await #check(InfiniteDeli.self, claims: \.staffGetABreak)
        }
        #expect(report?.violatedId == nil)
        print(report.map(String.init(describing:)) ?? "")
    }
}
