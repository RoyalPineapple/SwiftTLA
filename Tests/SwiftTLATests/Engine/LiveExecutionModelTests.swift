@_spi(Checking) @testable import SwiftTLA
import Testing

struct LiveExecutionModelTests {
    @Test("An offer waits only for real progress and can never be offered after a commit")
    func inputLifecycle() throws {
        func check(input: Bool = true, _ replies: [LiveExecution.Response],
                   _ expected: [LiveExecution.Demand], accepted: Bool) throws {
            var requests: [LiveExecution.Demand] = []
            var committed = 0
            var publications: [Int] = []
            func answer(_ demand: LiveExecution.Demand) throws -> LiveExecution.Response {
                let index = requests.count
                requests.append(demand)
                try #require(index < replies.count)
                return replies[index]
            }
            let result = try LiveExecution.drive(input: input, committed: &committed, offer: answer, turn: answer) {
                publications.append(requests.count - 1)
            }
            let moved = replies.indices.filter { replies[$0] == .moved }
            #expect(publications == moved)
            #expect(committed == moved.count)
            #expect(requests == expected)
            #expect(result == accepted)
        }
        try check(input: false, [.moved, .quiet], [.settle, .settle], accepted: true)
        try check([.quiet], [.offer], accepted: false)
        try check([.waiting, .quiet], [.offer, .firstTurn], accepted: false)
        try check([.waiting, .moved, .quiet, .quiet], [.offer, .firstTurn, .drain, .retry], accepted: false)
        try check([.waiting, .moved, .moved, .quiet, .moved, .moved, .quiet],
                  [.offer, .firstTurn, .drain, .drain, .retry, .settle, .settle], accepted: true)
    }

    @Test func failedPublicationKeepsTheCommitAndStopsBeforeAnotherTurn() {
        enum Fault: Error { case delivery }
        var committed = 0
        var attempted = 0
        #expect(throws: Fault.delivery) {
            try LiveExecution.drive(input: false, committed: &committed, offer: { _ in
                Issue.record("Startup cannot offer an input")
                return .quiet
            }, turn: { _ in
                attempted += 1
                return .moved
            }, publish: { throw Fault.delivery })
        }
        #expect(attempted == 1)
        #expect(committed == 1)
    }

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
