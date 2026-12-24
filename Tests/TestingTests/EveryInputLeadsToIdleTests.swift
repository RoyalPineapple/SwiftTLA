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

    @Test("A model with members and no input has no send to hang, so a process of it may run for ever")
    func noInput() async throws {
        let report = try await #check(AnnouncementListener.self)
        #expect(report.outcome == .held)
        #expect(report.longestRun == nil)
    }
}
