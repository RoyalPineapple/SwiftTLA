@_spi(Checking) @testable import SwiftTLA
import Testing

struct LiveExecutionModelTests {
    @Test("An offer is decided before any turn and never repeated")
    func inputLifecycle() throws {
        func check(input: Bool = true, _ replies: [Bool],
                   _ expected: [LiveExecution.Demand], accepted: Bool) throws {
            var requests: [LiveExecution.Demand] = []
            var order = _TurnOrder()
            var publications: [Int] = []
            func answer(_ demand: LiveExecution.Demand) throws -> Bool {
                let index = requests.count
                requests.append(demand)
                try #require(index < replies.count)
                return replies[index]
            }
            let result = try order.withRun(.actor) { run in
                try run.drive(input: input ? () : nil, offer: { _ in try answer(.offer) }) { active in
                    try active.execution.next(count: 1) { _, _ -> Int? in
                        try answer(.settle) ? 1 : nil
                    } != nil
                } publish: {
                    publications.append(requests.count - 1)
                }
            }
            let moved = replies.indices.filter { replies[$0] }
            #expect(publications == moved)
            #expect(order.execution.phase == .idle && order.execution.failure == .none)
            #expect(order.execution.inputCommitted == (input && accepted))
            #expect(order.execution.committed == moved.count - (input && accepted ? 1 : 0))
            #expect(requests == expected)
            #expect(result == accepted)
        }
        try check(input: false, [true, false], [.settle, .settle], accepted: true)
        try check([false], [.offer], accepted: false)
        try check([true, false], [.offer, .settle], accepted: true)
        try check([true, true, true, false], [.offer, .settle, .settle, .settle], accepted: true)
    }

    @Test(arguments: [false, true])
    func failedPublicationKeepsTheCommitAndStopsBeforeAnotherTurn(_ input: Bool) {
        enum Fault: Error { case delivery }
        var order = _TurnOrder()
        var attempted = 0
        #expect(throws: Fault.delivery) {
            try order.withRun(.actor) { run in
                try run.drive(input: input ? () : nil, offer: { _ in true }, turn: { active in
                    attempted += 1
                    return try active.execution.next(count: 1) { _, _ in 1 } != nil
                }, publish: { throw Fault.delivery })
            }
        }
        #expect(attempted == (input ? 0 : 1))
        #expect(order.execution.inputCommitted == input)
        #expect(order.execution.committed == (input ? 0 : 1))
        #expect(order.execution.phase == .stopped && order.execution.failure == .actor)
        #expect(throws: Refusal.self) { try order.execution.begin(inDomain: true) }
    }

    @Test("The first demand resets only round robin", arguments: [false, true])
    func firstDemand(_ oldestFirst: Bool) throws {
        var order = _TurnOrder()
        try order.withRun(.session) { run in
            try run.execution.prepare(count: 2, previous: [1, 2])
            try run.execution.commit(position: 1)
        }
        #expect(order.execution.scheduler.order == [2, 1])

        var picked: [Int] = []
        let accepted = try order.withRun(.session) { run in
            try run.drive(input: nil as Void?, offer: { _ in false }, turn: { active in
                try active.execution.next(count: 2, oldestFirst: oldestFirst) { position, _ -> Int? in
                    guard picked.isEmpty else { return nil }
                    picked.append(position)
                    return position
                } != nil
            }, publish: {})
        }
        #expect(accepted && picked == [oldestFirst ? 2 : 1])
        #expect(order.execution.committed == 1)
    }

    @Test func interruptedSessionRetainsSchedulerAge() throws {
        enum Fault: Error { case delivery }
        var order = _TurnOrder()
        #expect(throws: Fault.delivery) {
            try order.withRun(.session) { run in
                try run.drive(input: nil as Void?, offer: { _ in false }, turn: { active in
                    try active.execution.next(count: 2, oldestFirst: true) { _, _ in 1 } != nil
                }, publish: { throw Fault.delivery })
            }
        }
        #expect(order.execution.phase == .idle && order.execution.failure == .session)
        #expect(order.execution.scheduler.order == [2, 1])
        var tried: [Int] = []
        let accepted = try order.withRun(.session) { run in
            try run.drive(input: (), offer: { _ in true }, turn: { active in
                try active.execution.next(count: 2, oldestFirst: true) { position, _ -> Int? in
                    tried.append(position)
                    return nil
                } != nil
            }, publish: {})
        }
        #expect(accepted && tried == [2, 1])
        #expect(order.execution.inputCommitted && order.execution.committed == 0)
        #expect(order.execution.phase == .idle && order.execution.failure == .none)
    }

    @Test func firstFailureClearsPriorCommitmentAndIdentifiesTheEntry() throws {
        enum Fault: Error { case loading }
        let entries: [(_TurnOrder.Entry, LiveExecution.Failure)] = [
            (.actor, .actor), (.drain, .drain), (.reply, .actor), (.session, .session)
        ]
        for (entry, expected) in entries {
            var order = _TurnOrder()
            try order.withRun(.actor) { try $0.execution.commitInput() }
            #expect(throws: Fault.loading) {
                try order.withRun(entry) { _ in throw Fault.loading }
            }
            #expect(order.execution.failure == expected && !order.execution.hasCommitted)
            #expect(order.execution.phase == (entry == .drain ? .stopped : .idle))
        }
        let calls = ServiceCalls()
        func reply() throws -> Int {
            try _serviceAnswer([0, 1], site: "question", services: calls, choices: nil) { _ in 99 }
        }
        #expect(throws: Refusal.self) { try reply() }
        let question = try #require(calls.takeQuestions().first)
        try #require(calls.give(99, for: question))
        var order = _TurnOrder()
        var cleanups = 0
        do {
            _ = try order.withRun(.reply) { run in
                try run.drive(input: nil as Void?, offer: { _ in false }, turn: { active in
                    try active.execution.next(count: 1) { _, _ in try reply() } != nil
                }, publish: {
                    Issue.record("An invalid service answer committed")
                }, settle: { moved in
                    #expect(!moved)
                    cleanups += 1
                    throw Fault.loading
                })
            }
            Issue.record("The invalid reply was accepted")
        } catch let error as ServiceReplyOutsideDomain {
            #expect(error.site == "question" && error.reply == "99")
        }
        #expect(cleanups == 1)
        #expect(order.execution.failure == .invalidReply && order.execution.phase == .stopped)
        #expect(!order.execution.hasCommitted)
        #expect(throws: Refusal.self) { try order.withRun(.actor) { _ in Issue.record("Stopped run was entered") } }
        #expect(order.execution.failure == .invalidReply)
    }

    @Test("failure before commitment allows another input; failure after commitment stops the actor")
    func checksCommitment() throws {
        typealias Machine = _CheckedSubject<LiveExecution>
        let scenario = CheckRequest<Machine>("commitment", configuration: .init(stepLimit: 3),
            checking: Set(Machine.Property.allCases), deadlock: nil)
        // Three initial orders and two per nonzero budget count. Both input flags
        // reach running, successful completion and the four distinct failures.
        // At each count either nonempty order can also be prepared, with or without input.
        let report = try scenario.checkReport(maximumStates: 124)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected complete exploration, got \(report)")
            return
        }
        #expect(graph.states.count == 124)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.admittedRunEventuallyEnds]?.status == .satisfied)
        let states = try graph.states.map { try $0._systemModelForStep() }
        #expect(states.filter { !$0.prepared }.count == 108)
        #expect(states.allSatisfy { !$0.prepared || $0.phase == .running })
        for failure in [LiveExecution.Failure.drain, .invalidReply] {
            #expect(states.contains { $0.failure == failure && !$0.inputCommitted && $0.committed == 0 && $0.phase == .stopped })
        }
        #expect(states.contains { $0.failure == .actor && !$0.inputCommitted && $0.committed == 0 && $0.phase == .idle })
        #expect(states.contains { $0.failure == .actor && $0.inputCommitted && $0.committed == 0 && $0.phase == .stopped })
        #expect(states.contains { $0.failure == .session && $0.inputCommitted && $0.committed == 0 && $0.phase == .idle })
        #expect(states.contains { $0.failure == .actor && !$0.inputCommitted && $0.committed == 1 && $0.phase == .stopped })
        #expect(states.contains { $0.inputCommitted && $0.committed == 3 && $0.phase == .idle })
        let running = states.filter { $0.phase == .running && $0.committed == 1 }
        #expect(Set(running.map { $0.scheduler.order }) == [[1, 2], [2, 1]])

        let index = try #require(states.firstIndex { $0.phase == .stopped })
        let stopped = states[index]
        let forged = LiveExecution(stepLimit: stopped.stepLimit, scheduler: stopped.scheduler,
                                   phase: .idle, prepared: false, inputCommitted: false, committed: 0, failure: .none, everStopped: stopped.everStopped)
        let corrupted = try graph.states[index]._systemStored(forged)
        #expect(try corrupted.violatedInvariants(checking: [.stoppingIsPermanent], atLevel: 1) == [.stoppingIsPermanent])
    }

    @Test("A roster cannot keep an exhausted run alive by alternating orders")
    func cannotReorderIndefinitely() throws {
        var run = LiveExecution(stepLimit: 2)
        try run.begin(inDomain: true)
        try run.prepare(count: 2, previous: [2, 1])
        try run.commit(position: 2)
        try run.commit(position: 2)
        try run.prepare(count: 2, previous: [2, 1])
        #expect(throws: Refusal.self) { try run.prepare(count: 2, previous: [1, 2]) }
        #expect(run.scheduler.order == [2, 1] && run.committed == 2 && run.phase == .running)
        try run.finish()
        try run.begin(inDomain: true)
        try run.prepare(count: 2, previous: [1, 2])
        try run.commitInput()
        try run.prepare(count: 2, previous: [2, 1])
        #expect(run.inputCommitted && run.scheduler.order == [2, 1])
    }

    @Test("Only a committed position spends budget and moves to the back")
    func commitmentRotatesTheOwnedOrder() throws {
        var run = LiveExecution(stepLimit: 1)
        try run.begin(inDomain: true)
        try run.commitInput()
        #expect(throws: Refusal.self) { try run.commitInput() }
        try run.prepare(count: 2, previous: [2, 1])
        #expect(run.scheduler.order == [2, 1])
        #expect(throws: Refusal.self) { try run.commit(position: 3) }
        #expect(run.committed == 0 && run.scheduler.order == [2, 1])
        try run.commit(position: 2)
        #expect(run.committed == 1 && run.scheduler.order == [1, 2])
        #expect(throws: Refusal.self) { try run.commit(position: 1) }
        #expect(run.committed == 1 && run.scheduler.order == [1, 2])
        try run.finish()
        try run.begin(inDomain: true)
        #expect(!run.inputCommitted && run.committed == 0)
        try run.commit(position: 1)
        #expect(throws: Refusal.self) { try run.commitInput() }
        #expect(!run.inputCommitted && run.committed == 1)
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
