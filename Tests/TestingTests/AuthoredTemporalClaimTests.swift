@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// The checker reads a `@Temporal` property by calling the author's own property in each state and taking the truth
/// value of one leaf of its formula, whose shape the compiler read from the source.
@Suite("A temporal claim is checked by calling the author's own property")
struct AuthoredTemporalClaimTests {
    @Test("a public eventuality over a single state returns its checked report")
    func singleStateArrival() async throws {
        let report = try await #check(StationaryArrival.self, claims: \.arrives)
        #expect(report.outcome == .held)
        #expect(report.claims == ["arrives": .held])
        #expect(report.distinctStates == 1)
        #expect(report.transitions == 0)
        #expect(report.trace == nil)
    }

    @Test("a step claim relates the value before and after each step that changes it")
    func stepClaimHolds() async throws {
        let report = try await #check(ClimbingCounter.self, configuration: .init(allowReset: false), claims: \.climbs)
        #expect(report.outcome == .held)
        #expect(report.claims["climbs"] == .held)
    }

    @Test("a step claim that a step breaks fails")
    func stepClaimFails() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ClimbingCounter.self, configuration: .init(allowReset: false), claims: \.onlyClimbs)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("ClimbingCounter violated onlyClimbs") }
        }
        #expect(report?.outcome == .violated("onlyClimbs"))
    }

    @Test("a temporal method is one claim over each value of its parameter")
    func parameterizedClaim() async throws {
        // A method with an `@In` parameter cannot be named in `claims:` yet, so this checks every claim of the model.
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ClimbingCounter.self, configuration: .init(allowReset: false))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("ClimbingCounter violated onlyClimbs") }
        }
        #expect(report?.claims["onlyClimbs"] == .violated)
        #expect(report?.trace?.steps.compactMap { $0.state["count"] } == ["0", "1", "2", "3", "0"])
        #expect(report?.claims["returnsTo"] == .undetermined)
        #expect(report?.transitions == 3)

        // Admit the reset in the safety claim. Only a complete cycle establishes recurrence for all four targets.
        let complete = try await #check(ClimbingCounter.self, configuration: .init(allowReset: true))
        #expect(complete.transitions == 4)
        #expect(complete.distinctStates == 4)
        #expect(complete.claims["returnsTo"] == .held)
    }

    @Test("a conditional formula picks its branch in each starting state")
    func conditionalClaim() async throws {
        let report = try await #check(ClimbingCounter.self, configuration: .init(allowReset: false), claims: \.startsLow)
        #expect(report.outcome == .held)
    }

    @Test("a leaf that traps in the author's code is a crash")
    func trappingLeaf() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(DividingTemporal.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("DividingTemporal crashed") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "temporal claim divides")
        #expect(report?.claims == ["divides": .undetermined])
        #expect(!crash.signal.isEmpty)
    }
}
