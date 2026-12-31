@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// A temporal word on a Bool property is a claim about every complete run: `@Eventually` (`<>p`), `@AlwaysEventually`
/// (`[]<>p`), `@EventuallyAlways` (`<>[]p`) and `@LeadsTo(from:)` (`q ~> p`). The expectations are worked out by hand
/// from each fixture's runs.
@Suite("A temporal mark on a Bool property is checked over every run")
struct TemporalMarkTests {
    private static func violates<Model>(_ model: Model.Type, _ name: String,
        check: () async throws -> CheckReport) async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await check()
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("\(model) violated \(name)") }
        }
        #expect(report?.outcome == .violated(name))
    }

    @Test("a fair counter reaches its last value, stays there, and gets there from below")
    func fairCounterHolds() async throws {
        let report = try await #check(FinishingCounter.self, claims: \.finishes, \.settles, \.climbs)
        #expect(report.outcome == .held)
        #expect(report.claims["finishes"] == .held)
        #expect(report.claims["settles"] == .held)
        #expect(report.claims["climbs"] == .held)
    }

    @Test("a condition no run reaches fails")
    func unreachedConditionFails() async throws {
        try await Self.violates(FinishingCounter.self, "overshoots") {
            try await #check(FinishingCounter.self, claims: \.overshoots)
        }
    }

    @Test("a condition the run leaves for good does not recur")
    func leftConditionDoesNotRecur() async throws {
        try await Self.violates(FinishingCounter.self, "keepsRestarting") {
            try await #check(FinishingCounter.self, claims: \.keepsRestarting)
        }
    }

    @Test("without fairness a run may stop first, although the condition is reachable")
    func unfairRunMayStop() async throws {
        let reachable = try await #check(IdleCounter.self, claims: \.canFinish)
        #expect(reachable.outcome == .held)
        try await Self.violates(IdleCounter.self, "finishes") {
            try await #check(IdleCounter.self, claims: \.finishes)
        }
    }

    @Test("a swinging counter keeps coming back to zero, and comes down from the top")
    func swingingCounterRecurs() async throws {
        let report = try await #check(SwingingCounter.self, claims: \.returnsToZero, \.comesDown)
        #expect(report.outcome == .held)
    }

    @Test("a swinging counter never settles below the top")
    func swingingCounterNeverSettles() async throws {
        try await Self.violates(SwingingCounter.self, "staysLow") {
            try await #check(SwingingCounter.self, claims: \.staysLow)
        }
    }

    @Test("a model with members checks its marks over the whole model")
    func composedModel() async throws {
        let report = try await #check(MarkedTallyHolder.self, claims: \.reachesTwo, \.fills)
        #expect(report.outcome == .held)
        try await Self.violates(MarkedTallyHolder.self, "keepsEmptying") {
            try await #check(MarkedTallyHolder.self, claims: \.keepsEmptying)
        }
    }

    @Test("a claim per id holds when each customer is promised service")
    func perIdHolds() async throws {
        let report = try await #check(FairDeli.self, claims: \.everyoneEats)
        #expect(report.outcome == .held)
    }

    @Test("a claim per id fails when the counter may keep feeding the others")
    func perIdStarves() async throws {
        try await Self.violates(ShoutingDeli.self, "everyoneEats") {
            try await #check(ShoutingDeli.self, claims: \.everyoneEats)
        }
    }

    @Test("a claim per id over a constant names the guest who is never served")
    func idsFromAConstant() async throws {
        let report = try await #check(NumberedDeli.self, failing: \.everyoneEats)
        #expect(report.violatedId == "3")
        // A set may list its members in another order each time it is made. The ids keep one order.
        let ids = try NumberedDeli(configuredWith: .init()).temporalPropertyIds(checking: [.everyoneEats])
        #expect(ids == [.everyoneEats: ["1", "2", "3"]])
        #expect(report.distinctStates == 4)
    }

    @Test("a claim per id over ids from state names the customer who came in and was never fed")
    func idsThatComeAndGoName() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(AnnOnlyDeli.self, claims: \.everyoneWhoComesInEats)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("AnnOnlyDeli violated everyoneWhoComesInEats[bo].") }
        }
        let failed = try #require(report)
        #expect(failed.outcome == .violated("everyoneWhoComesInEats"))
        #expect(failed.violatedId == "bo")
        #expect(failed.distinctStates == 6)
    }

    @Test("a claim per id over ids from state is kept once, even if the Bool turns false again")
    func keptOnceStaysKept() async throws {
        let report = try await #check(LingeringDeli.self, claims: \.everyoneSeatedEats)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
    }
}
