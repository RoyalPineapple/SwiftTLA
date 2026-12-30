@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

/// The built-in claim "every input leads to idle": a model with an input must stop taking inside steps after each
/// input, or its `send` never returns.
struct EveryInputLeadsToIdleTests {
    @Test("A process that runs for ever after an input is a finding, with the cycle it repeats")
    func runawayProcess() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(RunawayPump.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RunawayPump never goes idle") }
        }
        let found = try #require(report)
        #expect(found.outcome == .neverIdle)
        let trace = try #require(found.trace)
        // From the start: the input, then the three strokes that come back to the first state of the cycle.
        #expect(trace.steps.first?.action == nil)
        #expect(trace.steps.dropFirst().first?.action?.hasPrefix("start") == true)
        let cycleStart = try #require(trace.cycleStart)
        #expect(trace.steps.count - 1 - cycleStart == 3)
        #expect(trace.steps.last?.state == trace.steps[cycleStart].state)
    }

    @Test("A linked private cycle keeps the owner busy after its last delivery")
    func linkedPump() async throws {
        var reports: [SwiftTLATesting.CheckReport] = []
        try await withKnownIssue {
            reports.append(try await #check(LinkedPumpStation.self))
            reports.append(try await #check(LinkedPumpStation.self, maximumStates: 6))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("LinkedPumpStation never goes idle") }
        }
        try #require(reports.count == 2)
        for report in reports {
            #expect(report.outcome == .neverIdle)
            #expect(report.distinctStates == 5 && report.transitions == 5)
            #expect(report.claims["idleOnlyAtStart"] == .held)
            #expect(report.claims["pumping"] == .reached)
            let steps = try #require(report.witnesses["pumping"]?.steps)
            try #require(steps.count == 3)
            #expect(steps[1].turn?.events.pending.count == 1)
            #expect(steps[2].turn?.events.pending.isEmpty == true)
            #expect(steps[2].turn?.events.delivered.first?.receiver == "pump")
            let trace = try #require(report.trace)
            let start = try #require(trace.cycleStart)
            #expect(trace.steps.count - 1 - start == 3)
            #expect(trace.steps.last?.state == trace.steps[start].state)
            #expect(report.reduction == nil)
        }
        #expect(reports[0].linkedRoles?.map(\.name) == ["pump"])
        #expect(reports[0].linkedRoles?.first?.fallback == "process scheduling")
        #expect(reports[0].reductionUnavailable == "linked member pump requires concrete states (process scheduling)")
        #expect(reports[1].reductionUnavailable == "a state limit was given")
        #expect(reports[0].witnesses["pumping"] == reports[1].witnesses["pumping"])
    }

    @Test("A process that stops after each input holds, and the report gives its longest run")
    func meteredProcess() async throws {
        let report = try await #check(MeteredPump.self)
        #expect(report.outcome == .held)
        #expect(report.longestRun == 3)
        #expect(report.description.contains("Longest run after an input: 3 inside steps"))
    }

    @Test("A step that may pick its way round again for ever is a finding, as for every claim the checker decides")
    func randomPickThatMayLoop() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(CoinFlipper.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("CoinFlipper never goes idle") }
        }
        #expect(report?.outcome == .neverIdle)
        let trace = try #require(report?.trace)
        let anchor = try #require(trace.cycleStart)
        let cycle = trace.steps.dropFirst(anchor + 1)
        // The tick has fired. Only the two false tosses can return to
        // this state without exiting the run and taking another input.
        #expect(cycle.compactMap { $0.choice?.values } == [[.bool(false)], [.bool(false)]])
        #expect(cycle.count == 2)
        #expect(cycle.last?.state == trace.steps[anchor].state)
    }

    @Test("A model with members and no input is not judged, and the report says so rather than claiming it stops")
    func noInput() async throws {
        let report = try await #check(AnnouncementListener.self)
        #expect(report.outcome == .held)
        #expect(report.longestRun == nil)
        #expect(report.idleNotJudged != nil)
        #expect(report.description.contains("Every input leads to idle: not judged"))
    }

    @Test("A model with an input whose process runs from its start is a finding: its actor never finishes starting")
    func runsFromStart() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(StartPump.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("StartPump never goes idle") }
        }
        #expect(try #require(report).outcome == .neverIdle)
    }

    /// Answers `false`, then `true` once, then `false` again: the process marks once and keeps asking.
    struct ReadySecondTime: ServicePoll.Probe {
        let calls = Calls()
        func ready() async -> Bool { await calls.next() == 2 }
    }

    actor Calls {
        var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }

    @Test("A turn that reads a service's answer is a step even when it changes nothing: the process asks again")
    func pollAsksAgain() async throws {
        let probe = ReadySecondTime()
        let actor = try await ServicePoll.Actor(services: probe)
        // The gateway answers on its own task: wait for it by time, not by a count of yields, which a busy machine
        // running other tests in parallel can use up first.
        let deadline = ContinuousClock.now + .seconds(30)
        while try await actor.model.marks == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try await actor.model.marks == 1)
        #expect(await probe.calls.count >= 2)
    }

    @Test("A fair probe can answer false forever")
    func serviceReplyMayChangeNothing() async throws {
        let report = try await #check(ServicePoll.self, claims: \.eventuallyMarked, failing: \.eventuallyMarked)
        let replies = try serviceRefutation(report, claim: "eventuallyMarked", initial: ServicePoll(configuredWith: .init()),
                                            property: .eventuallyMarked)
        #expect(replies.map(\.values) == [[.bool(false)]])
    }

    @Test("A repeating false answer is neither success with true nor a typed failure")
    func throwingServiceReplyMayChangeNothing() async throws {
        let report = try await #check(ThrowingPoll.self, claims: \.eventuallyDone, failing: \.eventuallyDone)
        let replies = try serviceRefutation(report, claim: "eventuallyDone", initial: ThrowingPoll(configuredWith: .init()),
                                            property: .eventuallyDone)
        // The first choice selects the nonthrowing arm. The second selects false.
        #expect(replies.map(\.values) == [[.bool(false), .bool(false)]])
    }
}
