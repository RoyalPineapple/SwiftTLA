import Testing
@testable import SwiftTLA

/// Linked models running on actors of their own end only where the check has no step, never lose a wake-up, and
/// stop with a named reason when the step budget runs out.
@Suite(.timeLimit(.minutes(2))) struct LinkedRunTests {
    private static func court<Rule: RallyRule>(_: Rule.Type, capacity: Int) -> ExploredSystem {
        // Mailboxes: 0 is Pong's (Ping sends to it), 1 is Ping's.
        ExploredSystem(
            members: [
                ExploredMember(Pong(), name: "pong", links: [(1, { _ in AnyHashable(Ping<Rule>.Input.ack) })]),
                ExploredMember(Ping<Rule>(), name: "ping", links: [(0, { _ in AnyHashable(Pong.Input.ball) })])
            ],
            mailboxes: [(capacity, 0), (capacity, 1)])
    }

    /// The hand-written TLA+ of the court (constants Cap, Rally, and Most for "a step waits for room for the most it
    /// can send"), checked with TLC on 23 Dec 2026, has these states and edges. The witness explorer agrees.
    @Test(arguments: [
        (1, false, 8, 8), (1, true, 11, 10), (2, false, 10, 12), (2, true, 15, 20)
    ])
    func explorerAgreesWithTLC(capacity: Int, rally: Bool, states: Int, edges: Int) {
        let graph = rally ? Self.court(Rally.self, capacity: capacity).explore()
            : Self.court(NoRally.self, capacity: capacity).explore()
        #expect(graph.states.count == states)
        #expect(graph.edges == edges)
    }

    private func runsEndWhereTheCheckHasNoStep<Rule: RallyRule>(_: Rule.Type, capacity: Int) async throws {
        let stuck = Self.court(Rule.self, capacity: capacity).explore().stuck
        for _ in 0..<500 {
            let court = await RunningCourt<Rule>(capacity: capacity)
            court.start()
            try await court.system.settle()
            let state = ExploredState(
                values: [AnyHashable(await court.pong.model), AnyHashable(await court.ping.model)],
                queues: [court.pongInbox.messages.map(AnyHashable.init), court.pingInbox.messages.map(AnyHashable.init)])
            #expect(stuck.contains(state), "the run settled where the check still has a step")
        }
    }

    @Test(arguments: [1, 2])
    func courtRunsEndWhereTheCheckHasNoStep(capacity: Int) async throws {
        try await runsEndWhereTheCheckHasNoStep(NoRally.self, capacity: capacity)
        try await runsEndWhereTheCheckHasNoStep(Rally.self, capacity: capacity)
    }

    /// Three relays, each sending to the next (or two sending to one), end where the check has no step.
    @Test(arguments: [[1, 2, 0], [2, 2, 0]], [1, 2])
    func relaysEndWhereTheCheckHasNoStep(targets: [Int], capacity: Int) async throws {
        let convert: (Relay.Send) -> AnyHashable = { send in
            guard case .ball(let hops) = send else { preconditionFailure("A relay sends only balls.") }
            return AnyHashable(Relay.Input.ball(hops))
        }
        let explored = ExploredSystem(
            members: (0..<3).map { ExploredMember(Relay(), name: "r\($0)", links: [(targets[$0], convert)]) },
            mailboxes: (0..<3).map { (capacity, $0) })
        let stuck = explored.explore().stuck
        for _ in 0..<300 {
            let system = LinkSystem()
            let boxes = (0..<3).map { _ in Mailbox<Relay.Input>(capacity: capacity) }
            let actors = (0..<3).map { LinkedActor(Relay(), name: "r\($0)", system: system) }
            for index in 0..<3 {
                await actors[index].connect(inboxes: [boxes[index]], ports: [LinkPort(boxes[targets[index]]) { send in
                    guard case .ball(let hops) = send else { preconditionFailure("A relay sends only balls.") }
                    return .ball(hops)
                }])
            }
            for actor in actors { actor.start() }
            let answer = await settled(system, showing:
                (0..<3).map { shown("r\($0)", actors[$0]) } + (0..<3).map { shown("box \($0)", boxes[$0]) })
            guard case .success = answer else {
                Issue.record("the relays did not settle cleanly: \(answer)")
                return
            }
            var values: [AnyHashable] = []
            for actor in actors { values.append(AnyHashable(await actor.model)) }
            let state = ExploredState(values: values, queues: boxes.map { $0.messages.map(AnyHashable.init) })
            #expect(stuck.contains(state), "the relays settled where the check still has a step")
        }
    }

    /// A refused reservation of one step is not erased by another step's reservation: the pop wakes the sender.
    @Test func aRefusedSenderIsWokenWhenRoomFrees() async throws {
        for _ in 0..<200 {
            let system = LinkSystem()
            let sender = LinkedActor(Burst(), name: "burst", system: system)
            let sink = LinkedActor(Sink(), name: "sink", system: system)
            let box = Mailbox<Sink.Input>(capacity: 2)
            await sender.connect(inboxes: [], ports: [LinkPort(box) { _ in .m }])
            await sink.connect(inboxes: [box], ports: [])
            sender.start()
            try await system.settle()
            #expect(await sender.model.big)
            #expect(await sink.model.got == 3)
        }
    }

    /// Giving back a slot nobody was refused wakes nobody, so two actors whose only steps are refused settle.
    @Test func refusedTurnsDoNotWakeEachOtherForever() async throws {
        let system = LinkSystem()
        let filler = LinkedActor(Filler(), name: "fill", system: system)
        let first = LinkedActor(RefusingSpinner(), name: "a", system: system)
        let second = LinkedActor(RefusingSpinner(), name: "b", system: system)
        let firstBox = Mailbox<RefusingSpinner.Input>(capacity: 2)
        let secondBox = Mailbox<RefusingSpinner.Input>(capacity: 2)
        await filler.connect(inboxes: [], ports: [LinkPort(firstBox) { _ in .m }, LinkPort(secondBox) { _ in .m }])
        await first.connect(inboxes: [firstBox], ports: [LinkPort(firstBox) { _ in .m }, LinkPort(secondBox) { _ in .m }])
        await second.connect(inboxes: [secondBox], ports: [LinkPort(secondBox) { _ in .m }, LinkPort(firstBox) { _ in .m }])
        filler.start()
        first.start()
        second.start()
        let answer = await settled(system, showing:
            [shown("fill", filler), shown("a", first), shown("b", second), shown("a's box", firstBox), shown("b's box", secondBox)])
        guard case .success = answer else {
            Issue.record("the system did not settle cleanly, though the check has no step: \(answer)")
            return
        }
        #expect(firstBox.messages.count == 1 && secondBox.messages.count == 1)
    }

    /// A delivery that sends into its own mailbox has the room its own message leaves.
    @Test func aDeliveryMaySendIntoItsOwnMailbox() async throws {
        let system = LinkSystem()
        let actor = LinkedActor(SelfLoop(), name: "self", system: system)
        let box = Mailbox<SelfLoop.Input>(capacity: 1)
        await actor.connect(inboxes: [box], ports: [LinkPort(box) { _ in .m }])
        actor.start()
        try await system.settle()
        #expect(await actor.model.got == 3)
        #expect(box.messages.isEmpty)
    }

    /// Two actors that bounce a ball forever are stopped by the system-wide budget.
    @Test func theBudgetStopsARallyBetweenActors() async throws {
        let system = LinkSystem()
        let first = LinkedActor(Bouncer(serves: true, tells: false), name: "a", system: system)
        let second = LinkedActor(Bouncer(serves: false, tells: false), name: "b", system: system)
        let firstBox = Mailbox<Bouncer.Input>(capacity: 1)
        let secondBox = Mailbox<Bouncer.Input>(capacity: 1)
        let unused = Mailbox<Bouncer.Input>(capacity: 1)
        await first.connect(inboxes: [firstBox], ports: [LinkPort(secondBox) { _ in .ball }, LinkPort(unused) { _ in .ball }])
        await second.connect(inboxes: [secondBox], ports: [LinkPort(firstBox) { _ in .ball }, LinkPort(unused) { _ in .ball }])
        first.start()
        second.start()
        let answer = await settled(system, showing:
            [shown("a", first), shown("b", second), shown("a's box", firstBox), shown("b's box", secondBox)])
        guard case .failure(.stillRunning) = answer else {
            Issue.record("a rally that never goes quiet was not stopped: \(String(describing: answer))")
            return
        }
        let hits = await first.model.hits + second.model.hits
        #expect(hits >= SystemScheduling.maximumInsideSteps() - 1)
        #expect(hits <= SystemScheduling.maximumInsideSteps() + 2 * 1024)
    }

    /// An actor with a message it can take takes it, even while two others bounce a ball forever on its caller's task.
    @Test func aHandOffDoesNotStarveTheActorThatMadeIt() async throws {
        let system = LinkSystem()
        let first = LinkedActor(Bouncer(serves: true, tells: false), name: "a", system: system)
        let second = LinkedActor(Bouncer(serves: false, tells: false), name: "b", system: system)
        let third = LinkedActor(Bouncer(serves: false, tells: true), name: "c", system: system)
        // Room for the third's one message, and in the second's mailbox room for the first's ball whatever the rally
        // does, so the first's delivery stays possible (weak fairness then says it runs).
        let firstBox = Mailbox<Bouncer.Input>(capacity: 4)
        let secondBox = Mailbox<Bouncer.Input>(capacity: 2)
        let thirdBox = Mailbox<Bouncer.Input>(capacity: 1)
        let unused = Mailbox<Bouncer.Input>(capacity: 1)
        await first.connect(inboxes: [firstBox], ports: [LinkPort(secondBox) { _ in .ball }, LinkPort(unused) { _ in .ball }])
        await second.connect(inboxes: [secondBox], ports: [LinkPort(thirdBox) { _ in .ball }, LinkPort(unused) { _ in .ball }])
        await third.connect(inboxes: [thirdBox], ports: [LinkPort(secondBox) { _ in .ball }, LinkPort(firstBox) { _ in .ball }])
        first.start()
        let answer = await settled(system, showing:
            [shown("a", first), shown("b", second), shown("c", third), shown("a's box", firstBox), shown("b's box", secondBox), shown("c's box", thirdBox)])
        guard case .failure(.stillRunning) = answer else {
            Issue.record("a rally that never goes quiet was not stopped by the budget: \(answer)")
            return
        }
        let firstHits = await first.model.hits
        #expect(firstHits > 0 || firstBox.messages.isEmpty, "the first actor has a message it can take and never took it")
    }

    /// A model that takes 150,000 steps before going quiet is stopped at exactly the budget.
    @Test func theBudgetStopsOneActorAtExactlyTheLimit() async throws {
        let system = LinkSystem()
        let actor = LinkedActor(QuietingCounter(), name: "counter", system: system)
        await actor.connect(inboxes: [], ports: [])
        actor.start()
        var stop: LinkStop?
        do throws(LinkStop) { try await system.settle() } catch { stop = error }
        #expect(stop == .stillRunning(model: "counter"))
        #expect(await actor.model.n == SystemScheduling.maximumInsideSteps())
    }

    /// The budget counts from the last time the system was quiet: two runs of 90,000 steps, quiet in between, are
    /// not stopped.
    @Test func theBudgetStartsAgainWhenTheSystemGoesQuiet() async throws {
        let system = LinkSystem()
        let first = LinkedActor(QuietingCounter(limit: 90_000), name: "first", system: system)
        await first.connect(inboxes: [], ports: [])
        first.start()
        try await system.settle()
        let second = LinkedActor(QuietingCounter(limit: 90_000), name: "second", system: system)
        await second.connect(inboxes: [], ports: [])
        second.start()
        try await system.settle()
        #expect(await first.model.n == 90_000)
        #expect(await second.model.n == 90_000)
    }

    /// Chain: the head sends `x` to the middle and `y` to the tail in one step; the middle answers `x` with `z` to the
    /// tail, which refuses `z` before `y`. In the check the head's step lands whole, so `y` is always first. If the
    /// runtime let the middle see `x` before `y` landed, the tail could get `z` first and the system would stop. (Batch
    /// is the one that fails on a runtime that publishes a mailbox at a time; here the middle is woken only after the
    /// head's pass, so the gap needs a middle that is already running, which this test rarely gets.)
    @Test(arguments: [1, 2, 4])
    func aStepsSendsLandTogetherAlongAChain(capacity: Int) async throws {
        for _ in 0..<500 {
            let system = LinkSystem()
            let middleBox = Mailbox<Note>(capacity: capacity)
            let tailBox = Mailbox<Note>(capacity: capacity)
            let head = LinkedActor(OneShot(kind: .chain), name: "head", system: system)
            let middle = LinkedActor(Middle(), name: "middle", system: system)
            let tail = LinkedActor(Tail(chain: true), name: "tail", system: system)
            await head.connect(inboxes: [], ports: [LinkPort(middleBox) { $0 }, LinkPort(tailBox) { $0 }])
            await middle.connect(inboxes: [middleBox], ports: [LinkPort(tailBox) { $0 }])
            await tail.connect(inboxes: [tailBox], ports: [])
            tail.start()
            middle.start()
            head.start()
            let answer = await settled(system, showing:
                [shown("head", head), shown("middle", middle), shown("tail", tail), shown("middle's box", middleBox), shown("tail's box", tailBox)])
            guard case .success = answer else {
                Issue.record("the chain did not settle cleanly: \(answer)")
                return
            }
            let ended = await tail.model
            #expect(ended.ys == 1 && ended.others == 1)
        }
    }

    /// Batch: one sender puts two `y`s on the tail's mailbox in one step and another puts `e`; the tail refuses `e`
    /// between the two `y`s, which the check never shows.
    @Test(arguments: [3, 4])
    func aStepsSendsToOneMailboxLandTogether(capacity: Int) async throws {
        for _ in 0..<500 {
            let system = LinkSystem()
            let tailBox = Mailbox<Note>(capacity: capacity)
            let batch = LinkedActor(OneShot(kind: .batch), name: "batch", system: system)
            let lone = LinkedActor(OneShot(kind: .lone), name: "lone", system: system)
            let tail = LinkedActor(Tail(chain: false), name: "tail", system: system)
            await batch.connect(inboxes: [], ports: [LinkPort(tailBox) { $0 }, LinkPort(tailBox) { $0 }])
            await lone.connect(inboxes: [], ports: [LinkPort(tailBox) { $0 }])
            await tail.connect(inboxes: [tailBox], ports: [])
            tail.start()
            batch.start()
            lone.start()
            let answer = await settled(system, showing:
                [shown("batch", batch), shown("lone", lone), shown("tail", tail), shown("tail's box", tailBox)])
            guard case .success = answer else {
                Issue.record("the batch did not settle cleanly: \(answer)")
                return
            }
            let ended = await tail.model
            #expect(ended.ys == 2 && ended.others == 1)
        }
    }
}
