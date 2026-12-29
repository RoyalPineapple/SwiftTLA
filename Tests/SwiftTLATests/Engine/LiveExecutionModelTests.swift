@_spi(Checking) @testable import SwiftTLA
import Testing

struct LiveExecutionModelTests {
    @Test("failure before commitment allows another input; failure after commitment stops the actor")
    func checksCommitment() throws {
        let scenario = CheckRequest<LiveExecution>("commitment", configuration: .init(stepLimit: 3),
            checking: Set(LiveExecution.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty)
        let states = graph.transitions.keys
        #expect(states.contains { $0.failed && $0.committed == 0 && $0.phase == .idle })
        #expect(states.contains { $0.failed && $0.committed == 1 && $0.phase == .stopped })
        #expect(states.contains { $0.committed == 3 && $0.phase == .idle })
        let report = try scenario.checkReport(maximumStates: 100)
        guard case .exhausted(let reached) = report.outcome else {
            Issue.record("\(report.description)")
            return
        }
        #expect(reached.temporalResults[.admittedRunEventuallyEnds]?.status == .satisfied)
        let stopped = try #require(states.first { $0.phase == .stopped })
        let corrupted = stopped.replacing(phase: .idle, committed: 0, failed: false)
        #expect(try corrupted.violatedInvariants(checking: [.stoppingIsPermanent], atLevel: 1) == [.stoppingIsPermanent])
    }

    @Test("closed and stopped inputs take precedence, cancellation precedes the step limit")
    func checksAdmission() {
        for stopped in [false, true] {
            for inDomain in [false, true] {
                let expected: LiveExecution.ActorAdmission = stopped ? .stopped : (inDomain ? .admit : .outOfDomain)
                #expect(LiveExecution.actorAdmission(stopped: stopped, inDomain: inDomain) == expected)
            }
        }
        for connected in [false, true] {
            for running in [false, true] {
                let expected: LiveExecution.SessionAdmission = !connected ? .closed : (running ? .reentrant : .admit)
                #expect(LiveExecution.sessionAdmission(connected: connected, running: running) == expected)
            }
        }
        for steps in 0...4 {
            for cancelled in [false, true] {
                let expected: LiveExecution.StepAdmission = cancelled ? .cancelled : (steps < 3 ? .admit : .limit)
                #expect(LiveExecution.stepAdmission(steps: steps, limit: 3, cancelled: cancelled) == expected)
            }
        }
    }
}

private extension LiveExecution {
    func replacing(phase phaseValue: Phase? = nil, committed committedValue: Int? = nil,
        failed failedValue: Bool? = nil) -> Self {
        Self(stepLimit: stepLimit, phase: phaseValue ?? phase, committed: committedValue ?? committed,
            failed: failedValue ?? failed, everStopped: everStopped)
    }
}
