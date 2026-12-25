@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// The built-in claim "every input leads to idle": a model with an input must stop taking inside steps after each
/// input, or its `send` never returns.
struct EveryInputLeadsToIdleTests {
    @Test("A process that runs for ever after an input is a finding, with the cycle it repeats")
    func runawayProcess() async throws {
        var report: CheckReport?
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

    @Test("A process that stops after each input holds, and the report gives its longest run")
    func meteredProcess() async throws {
        let report = try await #check(MeteredPump.self)
        #expect(report.outcome == .held)
        #expect(report.longestRun == 3)
        #expect(report.description.contains("Longest run after an input: 3 inside steps"))
    }

    @Test("A step that may pick its way round again for ever is a finding, as for every claim the checker decides")
    func randomPickThatMayLoop() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(CoinFlipper.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("CoinFlipper never goes idle") }
        }
        #expect(report?.outcome == .neverIdle)
        #expect(report?.trace?.cycleStart != nil)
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
        var report: CheckReport?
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
        let actor = try await ServicePoll.Machine.Actor(services: probe)
        // The gateway answers on its own task: wait for it by time, not by a count of yields, which a busy machine
        // running other tests in parallel can use up first.
        let deadline = ContinuousClock.now + .seconds(30)
        while try await actor.model.marks == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try await actor.model.marks == 1)
        #expect(await probe.calls.count >= 2)
    }

    @Test("A claim whose fairness rests on a service reply that changes something is not judged")
    func serviceReplyMayChangeNothing() async throws {
        var report: CheckReport?
        await withKnownIssue {
            report = try await #check(ServicePoll.self)
        }
        let checked = try #require(report)
        #expect(checked.claims["eventuallyMarked"] == .undetermined)
        #expect(checked.claimsNotJudged?.contains("eventuallyMarked") == true)
    }

    @Test("The same holds for a service that can fail")
    func throwingServiceReplyMayChangeNothing() async throws {
        var report: CheckReport?
        await withKnownIssue {
            report = try await #check(ThrowingPoll.self)
        }
        let checked = try #require(report)
        #expect(checked.claims["eventuallyDone"] == .undetermined)
        #expect(checked.claimsNotJudged?.contains("eventuallyDone") == true)
    }
}
