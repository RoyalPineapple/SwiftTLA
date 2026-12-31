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

    @Test("The leaf selects each endpoint with its own offset and reads the predicate on the source")
    func selectedLeaf() throws {
        var machine = try TypedStepLeaf(configuredWith: .init())
        let ids = try machine.temporalPropertyIds(checking: [.shiftedBounds])
        #expect(ids[.shiftedBounds] == ["1", "2"])
        let formulas = try machine.temporalProperties(checking: [.shiftedBounds])
        let tests = try #require(formulas[.shiftedBounds]).predicates
        let zero = machine.snapshot
        try machine.step(.advance)
        let one = machine.snapshot
        try machine.step(.advance)
        let two = machine.snapshot
        let first = try tests.map { try $0(zero, one) }
        let second = try tests.map { try $0(one, two) }
        #expect(first == [true, true, true, true])
        // The Bool stays true. Only the second shifted value reaches four.
        #expect(second == [true, true, true, false])
    }

    @Test("A quantified step violation names its offset before the second transition is retained")
    func selectedLeafReport() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(TypedStepLeaf.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("TypedStepLeaf violated shiftedBounds[2].") }
        }
        let failed = try #require(report)
        #expect(failed.outcome == .violated("shiftedBounds"))
        #expect(failed.violatedId == "2")
        #expect(failed.transitions == 1)
        #expect(failed.trace?.steps.compactMap { $0.state["value"] } == ["0", "1", "2"])
    }

    @Test("A holder skips the unchanged Bool on its first move and rejects the second")
    func selectedHolder() async throws {
        let report = try await #check(TypedStepHolder.self, claims: \.finishesEarly, failing: \.finishesEarly)
        #expect(report.outcome == .violated("finishesEarly"))
        #expect(report.claims == ["finishesEarly": .violated])
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == nil)
        #expect(trace.steps.map { $0.turn?.events.moves.first?.action } == [nil, "advance", "advance"])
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
