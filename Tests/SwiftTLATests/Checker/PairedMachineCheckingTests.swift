@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// Two machines checked together: the generated pair, its check and its live session.
struct PairedMachineCheckingTests {
    private typealias Desk = LendingDesk.Interleaving

    private func actions<Machine: StateMachine>(_ report: CheckReport<Machine>) -> [Machine.Action]? {
        guard case .counterexample(let witness) = report.outcome else { return nil }
        return witness.transitions.compactMap(\.action)
    }

    private func queueRejections<Machine: StateMachine>(for action: Machine.Action, in machine: Machine) throws -> Int {
        let observations = CheckingContextObservations()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters(), observations: observations)
        let enabled = try machine.visitSuccessors(for: action, checking: &context) { _ in
            Issue.record("A disabled delivery returned a successor")
            return false
        }
        try #require(!enabled)
        return observations.queueCapacityRejections
    }

    @Test("the pair's reachable states include states with a message waiting")
    func reachesStatesWithAWaitingMessage() throws {
        let report = try LendingDesk.Machine.makeMachine().checkReport(
            properties: [.messageWaits, .holdsWhileOpen, .desk_canOpen, .borrower_canHold], checkDeadlock: true, maximumStates: 10_000)

        guard case .reached(let path, _)? = report.goals[.messageWaits] else {
            Issue.record("\(report)")
            return
        }
        // One step puts a message in a queue, and no delivery has run yet. The desk's steps are tried first:
        // the outside world may send the wired `requested`, and the closed desk answers it with a recall.
        #expect(path.compactMap(\.action) == [.desk_requested])
        // Each model's own goal is still checked in the pair, under the model's role.
        for goal in [Desk.Property.holdsWhileOpen, .desk_canOpen, .borrower_canHold] {
            guard case .reached? = report.goals[goal] else {
                Issue.record("\(goal) in \(report)")
                continue
            }
        }
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        // 2 desk phases, 3 borrower phases and the two queues give more states than the 6 quiet ones.
        #expect(graph.transitions.count > 6)
    }

    @Test("a rule over both states and the two built-in checks hold on the pair")
    func ruleOverBothStatesHolds() throws {
        let report = try LendingDesk.Machine.makeMachine().checkReport(
            properties: [.HeldBookNeedsOpenDesk, .NoUnacceptedMessage, .NoQueueOverfill], checkDeadlock: true, maximumStates: 10_000)

        guard case .exhausted = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(report.description.contains("HeldBookNeedsOpenDesk  HELD in every checked state"))
        #expect(report.description.contains("NoUnacceptedMessage  HELD in every checked state"))
        #expect(report.description.contains("NoQueueOverfill  HELD in every checked state"))
    }

    @Test("a missing effect passes the check of each model alone and fails the check of the pair")
    func seededCoordinationDefect() throws {
        typealias Seeded = LendingDeskWithoutRecall
        let desk = try Seeded.Desk.Machine.makeMachine().checkReport(
            properties: Set(Seeded.Desk.Machine.Property.allCases), checkDeadlock: true, maximumStates: 1_000)
        let borrower = try Seeded.Borrower.Machine.makeMachine().checkReport(
            properties: Set(Seeded.Borrower.Machine.Property.allCases), checkDeadlock: true, maximumStates: 1_000)
        let pair = try Seeded.Machine.makeMachine().checkReport(
            properties: [.HeldBookNeedsOpenDesk], checkDeadlock: true, maximumStates: 10_000)

        guard case .exhausted = desk.outcome, case .exhausted = borrower.outcome else {
            Issue.record("\(desk)\n\(borrower)")
            return
        }
        // The desk lends, then closes without a recall: the borrower still waits for a book of a closed desk.
        #expect(actions(pair) == [.desk_open, .borrower_request, .deliver_borrower_request, .desk_close])
        #expect(pair.description.contains("HeldBookNeedsOpenDesk  VIOLATED"))
        // The report names the message that waits between the two steps.
        #expect(pair.description.contains(".borrower_request → borrowerPhase: waiting, deskPhase: open · borrower sent request()"))
    }

    @Test("a message the receiver cannot accept fails the check unless its wire discards it")
    func unacceptedMessage() throws {
        typealias Strict = LendingDeskReportingUnaccepted
        let strict = try Strict.Machine.makeMachine().checkReport(
            properties: [.NoUnacceptedMessage], checkDeadlock: true, maximumStates: 10_000)

        // A request reaches the closed desk, which recalls a book the idle borrower does not hold.
        #expect(actions(strict) == [.desk_requested])
        #expect(strict.coverage.context.traversal?.queueCapacityRejections == 0)
        var waiting = try Strict.Interleaving.makeMachine()
        try waiting.send(.desk_requested)
        #expect(try queueRejections(for: .deliver_desk_recall, in: waiting) == 0)

        // The live pair refuses the step whose message cannot be delivered, and changes nothing.
        var refusing = try Strict.Machine.makeMachine()
        let before = refusing.state
        #expect(try refusing.isEnabled(.desk(.requested)))
        #expect(throws: PairedMachineError.undeliveredMessage) { try refusing.send(.desk(.requested)) }
        #expect(refusing.state == before)

        // With `unaccepted: .discard` the same step runs and the message is dropped.
        var discarding = try LendingDesk.Machine.makeMachine()
        try discarding.send(.desk(.requested))
        #expect(discarding.state.borrower.phase == .idle)
        #expect(try discarding.interleaving.enabledActions().allSatisfy { $0 != .discard_desk_recall && $0 != .deliver_desk_recall })
    }

    @Test("a step waits while its messages do not fit in the queue")
    func stepWaitsForRoomInTheQueue() throws {
        var meter = try MeterAndLog.Interleaving.makeMachine()

        // One tick puts two readings in a queue of two.
        try meter.send(.meter_tick)
        #expect(try !meter.isEnabled(.meter_tick))
        try meter.send(.deliver_meter_reading)
        // One free place is not enough for two readings.
        #expect(try !meter.isEnabled(.meter_tick))
        try meter.send(.deliver_meter_reading)
        #expect(try meter.isEnabled(.meter_tick))

        let report = try MeterAndLog.Machine.makeMachine().checkReport(
            properties: [.NoQueueOverfill, .NoUnacceptedMessage, .readInOrder], checkDeadlock: false, maximumStates: 100_000)
        guard case .reached? = report.goals[.readInOrder] else {
            Issue.record("\(report)")
            return
        }
        #expect(report.description.contains("NoQueueOverfill  HELD in every checked state"))
    }

    @Test("a waiting delivery does happen: a recall always arrives")
    func deliveryIsFair() throws {
        let report = try LendingDesk.Machine.makeMachine().checkReport(
            properties: [.RecallArrives], checkDeadlock: true, maximumStates: 10_000)

        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(graph.temporalResults[.RecallArrives]?.status == .satisfied)
        #expect(report.coverage.context.pairQueueCapacity == 2)
        #expect(report.coverage.propertyResults[.RecallArrives]?.observed == .satisfied)
        #expect(report.coverage.effectiveFairness?.allSatisfy { !$0.isStrong } == true)
        // The only fairness is the pair's own: each delivery, and deliver-or-discard for the discarding wire.
        #expect(report.effectiveFairness?.map(\.name) == ["deliver_borrower_request", "deliver_desk_recall or discard_desk_recall"])
    }

    @Test("the live pair delivers messages in the order they were sent")
    func livePairDeliversInOrder() throws {
        var pair = try MeterAndLog.Machine.makeMachine()

        try pair.send(.meter(.tick))

        #expect(pair.state.meter.ticks == 1)
        #expect(pair.state.log.previous == 11)
        #expect(pair.state.log.last == 12)

        // The outside world may also send a wired action. A delivery is not among the pair's actions.
        try pair.send(.log(.record(value: 5)))
        #expect(pair.state.log.last == 5)
        let next = try pair.successors()
        #expect(next.contains { $0.action == .meter(.tick) && $0.machine.state.log.last == 22 })
        #expect(next.count == 23)
    }

    @MainActor
    @Test("When both queues can deliver, the connected send drains the first queue before the reply")
    func connectedDeliveryMatchesTheCheckedPriorityPath() throws {
        typealias Pair = QueuePriorityPair
        let pair = try Pair.Machine.makeMachine()
        var path = pair.interleaving
        let report = try pair.checkReport(properties: [], checkDeadlock: false, maximumStates: 512)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the queue-priority graph to exhaust. \(report)")
            return
        }

        let steps: [Pair.Interleaving.Action] = [
            .sender_begin, .deliver_sender_reading, .deliver_sender_reading, .deliver_receiver_acknowledge
        ]
        let expectedQueues = [
            " · sender sent reading(value:), reading(value:)",
            " · sender sent reading(value:) · receiver sent acknowledge()",
            " · receiver sent acknowledge()",
            "",
        ]
        for (index, action) in steps.enumerated() {
            let before = path.snapshot
            try path.send(action)
            #expect(graph.transitions[before]?.contains { $0.action == action && $0.target == path.snapshot } == true)
            let description = path.describeForReport(path.snapshot)
            let queues = expectedQueues[index]
            #expect(queues.isEmpty ? !description.contains(" sent ") : description.hasSuffix(queues))
            if index == 1 {
                #expect(try path.isEnabled(.deliver_sender_reading))
                #expect(try path.isEnabled(.deliver_receiver_acknowledge))
            }
        }

        enum Observation: Equatable {
            case sender(PrioritySenderEffect)
            case receiver(PriorityReceiverEffect)
        }
        var observed: [Observation] = []
        let session = pair.connect { _ in
            (sender: { observed.append(.sender($0)) }, receiver: { observed.append(.receiver($0)) })
        }
        try session.send(.sender(.begin))
        #expect(observed == [.receiver(.observedReading(value: 1)), .receiver(.observedReading(value: 2)),
                             .sender(.observedAcknowledgment)])
        #expect(session.machine.interleaving.snapshot == path.snapshot)
    }

    @MainActor
    @Test("A paired receiver sees both committed updates and reentry preserves the remaining delivery order")
    func pairedReceiverReentersAfterPublication() throws {
        typealias Pair = QueuePriorityPair
        enum Request: Equatable {
            case sender(PrioritySenderEffect)
            case receiver(PriorityReceiverEffect)
        }

        let pair = try Pair.Machine.makeMachine()
        var afterOuterSend = pair
        try afterOuterSend.send(.sender(.begin))
        var afterNestedSend = afterOuterSend
        try afterNestedSend.send(.receiver(.refuseSecond))

        var receive: (Request) -> Void = { _ in }
        let session = pair.connect { _ in
            (sender: { receive(.sender($0)) }, receiver: { receive(.receiver($0)) })
        }
        defer { receive = { _ in } }
        var requests: [Request] = []
        var observed: [Pair.Interleaving.Snapshot] = []
        var nested: [Result<Void, any Error>] = []
        receive = { request in
            requests.append(request)
            observed.append(session.machine.interleaving.snapshot)
            if request == .receiver(.observedReading(value: 1)) {
                nested.append(Result { try session.send(.sender(.begin)) })
                nested.append(Result { try session.send(.receiver(.refuseSecond)) })
            }
        }

        _ = try session.machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 512)
        #expect(requests.isEmpty)
        #expect(session.machine.interleaving.snapshot == pair.interleaving.snapshot)

        try session.send(.sender(.begin))
        try #require(nested.count == 2)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try nested[0].get() }
        try nested[1].get()
        #expect(requests == [.receiver(.observedReading(value: 1)), .receiver(.observedReading(value: 2)),
                             .sender(.observedAcknowledgment)])
        #expect(observed == [afterOuterSend.interleaving.snapshot, afterNestedSend.interleaving.snapshot,
                             afterNestedSend.interleaving.snapshot])
        #expect(session.machine.interleaving.snapshot == afterNestedSend.interleaving.snapshot)
    }

    @MainActor
    @Test("Refusing a later queued reading rolls back both participants and suppresses earlier unwired effects")
    func connectedRefusalDiscardsEarlierDeliveries() throws {
        typealias Pair = QueuePriorityPair
        let senderQueue = try #require(TLAStateProjection.Token(validating: "senderOutbox"))
        let receiverQueue = try #require(TLAStateProjection.Token(validating: "receiverOutbox"))
        func queueCounts(_ interleaving: Pair.Interleaving) throws -> [Int] {
            let projected = try interleaving.formalProjection(of: interleaving.snapshot)
            return try [senderQueue, receiverQueue].map { queue in
                let value = try #require(projected.value(for: queue))
                guard case .tuple(let messages) = value else {
                    Issue.record("Expected messages in \(queue), found \(value)")
                    return -1
                }
                return messages.count
            }
        }

        var senderEffects: [PrioritySenderEffect] = []
        var receiverEffects: [PriorityReceiverEffect] = []
        let session = try Pair.Machine.makeMachine().connect { _ in
            (sender: { senderEffects.append($0) }, receiver: { receiverEffects.append($0) })
        }
        try session.send(.receiver(.refuseSecond))
        let before = session.machine.interleaving
        let participants = session.machine.state
        #expect(!participants.receiver.acceptsSecond)
        #expect(try queueCounts(before) == [0, 0])

        // The checker exposes tentative deliveries; the app commits only after every queue settles.
        var path = before
        try path.send(.sender_begin)
        #expect(try queueCounts(path) == [2, 0])
        try path.send(.deliver_sender_reading)
        #expect(path.state.senderStarted)
        #expect(path.state.receiverLatest == 1)
        #expect(try queueCounts(path) == [1, 1])
        #expect(try path.describeEffects(arrivingAt: path.snapshot).count == 1)
        #expect(try !path.isEnabled(.deliver_sender_reading))
        try path.send(.deliver_receiver_acknowledge)
        #expect(try queueCounts(path) == [1, 0])
        #expect(try path.describeEffects(arrivingAt: path.snapshot).count == 1)
        #expect(try !path.isEnabled(.deliver_sender_reading))

        #expect(try session.machine.isEnabled(.sender(.begin)))
        #expect(throws: PairedMachineError.undeliveredMessage) { try session.send(.sender(.begin)) }
        #expect(session.machine.state == participants)
        #expect(session.machine.interleaving.snapshot == before.snapshot)
        #expect(try queueCounts(session.machine.interleaving) == [0, 0])
        #expect(senderEffects.isEmpty)
        #expect(receiverEffects.isEmpty)
    }

    @Test("two full queues whose deliveries each need room in the other queue are a deadlock the check reports")
    func fullQueuesDeadlock() throws {
        let report = try EndlessRally.Machine.makeMachine().checkReport(properties: [], checkDeadlock: true, maximumStates: 1_000)

        // The outside world also hits. With two balls waiting each way, each delivery would add a third ball.
        let blocked: [EndlessRally.Interleaving.Action] = [.server_serve, .server_hit, .returner_hit, .returner_hit]
        #expect(actions(report) == blocked)
        #expect(report.coverage.deadlockResult?.observed == .violated)
        #expect(try #require(report.coverage.context.traversal?.queueCapacityRejections) > 0)

        var waiting = try EndlessRally.Interleaving.makeMachine()
        for action in blocked { try waiting.send(action) }
        #expect(try queueRejections(for: .deliver_server_ball, in: waiting) == 1)
        #expect(try queueRejections(for: .deliver_returner_ball, in: waiting) == 1)
        #expect(report.description.contains("DEADLOCK"))
    }

    @Test("the live pair refuses a step whose deliveries never settle")
    func endlessDeliveriesAreRefused() throws {
        // The check ends: the rally is a cycle of a few states.
        let report = try EndlessRally.Machine.makeMachine().checkReport(
            properties: [.ballInPlay, .NoQueueOverfill, .NoUnacceptedMessage], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted = report.outcome, case .reached? = report.goals[.ballInPlay] else {
            Issue.record("\(report)")
            return
        }

        // The live pair would deliver forever. It stops at the first repeated state and changes nothing.
        var rally = try EndlessRally.Machine.makeMachine()
        let before = rally.interleaving.snapshot
        #expect(try rally.isEnabled(.server(.serve)))
        #expect(throws: PairedMachineError.deliveriesDoNotSettle) { try rally.send(.server(.serve)) }
        #expect(rally.interleaving.snapshot == before)
        #expect(rally.state.server.serves == 0)
    }

    @MainActor
    @Test("the live session delivers wired effects to the other model and hands unwired effects to the receivers")
    func liveSessionRoutesEffects() throws {
        let log = LendingLog()
        let session = try LendingDesk.Machine.makeMachine().connect { _ in
            (desk: { command in log.events.append("desk.\(command)") }, borrower: BorrowerDriver(log: log))
        }

        try session.send(.desk(.open))
        #expect(log.events.isEmpty)

        // `request` is wired: the desk takes `requested` before `send` returns, and its `lend` is not wired.
        try session.send(.borrower(.request))
        #expect(log.events == ["desk.lend"])
        #expect(session.machine.state.borrower.phase == .waiting)

        try session.send(.borrower(.received))
        // `close` issues `notice` (not wired), then `recall` (wired). The borrower's `giveBack` issues `dropOff`.
        try session.send(.desk(.close))
        #expect(log.events == ["desk.lend", "desk.notice", "borrower.dropOff"])
        #expect(session.machine.state == .init(desk: .init(phase: .closed), borrower: .init(phase: .idle)))

        // A step the model cannot take changes nothing and reaches no receiver.
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try session.send(.borrower(.received)) }
        #expect(log.events.count == 3)
    }

    @Test("the pair's public values are Sendable")
    func publicValuesAreSendable() {
        func sendable<Value: Sendable>(_: Value.Type) {}
        sendable(LendingDesk.Machine.self)
        sendable(LendingDesk.State.self)
        sendable(LendingDesk.Action.self)
        // The receiver of an enum of effects is a closure that stays on the session's actor, so the pair's
        // receiver tuple is not Sendable. A protocol receiver still is.
        sendable(LendingDesk.Borrower.State.Effects.Receiver.self)
        sendable(LendingDesk.Interleaving.self)
    }
}
