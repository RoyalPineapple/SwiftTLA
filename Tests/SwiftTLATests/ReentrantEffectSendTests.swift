import SwiftTLA
import Testing

/// A send made while another send of the same session is in flight runs at once, inside it.
@MainActor
struct ReentrantEffectSendTests {
    private let begun: [DeliveryCommand] = [.open(channel: 0), .label(name: "ready", urgent: true), .close]

    @Test("a handler that sends directly gets the nested step's requests before the outer step's next request",
          arguments: EffectReceiverForm.allCases)
    func nestedSendDeliversInsideTheOuterDelivery(form: EffectReceiverForm) throws {
        let session = try form.connect()
        let send = session.send
        var nested: [Result<Void, any Error>] = []
        // The handler holds the session's own synchronous `send`, not the async closure it was given.
        session.log.onDelivery = { command in
            guard command == .open(channel: 0) else { return }
            nested.append(Result { try send(.reply) })
        }

        try session.send(.begin)

        #expect(nested.count == 1)
        try nested[0].get()
        // `reply` issues one `close`. It arrives after `open`, which caused it, and before `label`.
        #expect(session.log.commands == [begun[0], .close, begun[1], begun[2]])
        #expect(session.log.records.map(\.stage) == [1, 2, 2, 2])
        #expect(try session.state().stage == 2)

        // The session is idle again: the next send is an ordinary one.
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try session.send(.reply) }
        #expect(session.log.records.count == 4)
    }

    @Test("a nested send the machine rejects throws to the handler, and the outer send delivers the rest",
          arguments: EffectReceiverForm.allCases)
    func rejectedNestedSendLeavesTheOuterDeliveryWhole(form: EffectReceiverForm) throws {
        let session = try form.connect()
        let send = session.send
        var nested: [Result<Void, any Error>] = []
        // `begin` is not enabled once the outer `begin` is committed. Every delivery tries it.
        session.log.onDelivery = { _ in nested.append(Result { try send(.begin) }) }

        try session.send(.begin)

        #expect(nested.count == 3)
        for attempt in nested {
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try attempt.get() }
        }
        #expect(session.log.commands == begun)
        #expect(session.log.records.map(\.stage) == [1, 1, 1])
        #expect(try session.state().stage == 1)
    }

    @Test("a session closed inside a delivery delivers the rest of that send and refuses every later send",
          arguments: EffectReceiverForm.allCases)
    func closeInsideADeliveryRefusesLaterSends(form: EffectReceiverForm) throws {
        let session = try form.connect()
        let send = session.send
        let close = session.close
        var nested: [Result<Void, any Error>] = []
        session.log.onDelivery = { command in
            guard command == .open(channel: 0) else { return }
            close()
            nested.append(Result { try send(.reply) })
        }

        try session.send(.begin)

        // The send in flight took the receiver before the close, so its other two requests arrive.
        #expect(session.log.commands == begun)
        #expect(nested.count == 1)
        #expect(throws: CancellationError.self) { try nested[0].get() }
        #expect(throws: CancellationError.self) { try session.send(.reply) }
        #expect(try session.state().stage == 1)
    }

    // Documents a limit: the outer step copied the machine before the nested send committed.
    @Test("a step that sends before it returns replaces the nested send's commit with its own")
    func sendInsideAStepIsReplacedByTheOuterCommit() throws {
        let log = DeliveryLog()
        var sendNested: @MainActor (DeliveryStep) throws -> Void = { _ in }
        // The session is wired by hand: a generated step cannot reach its session.
        let session = TransitionEffectSession<Int, DeliveryStep, DeliveryCommandRequests>.connect(
            machine: 0,
            performing: { count, step in
                if step == .begin { try sendNested(.reply) }
                count += 1
                let command: DeliveryCommand = step == .begin ? .open(channel: count) : .close
                return [{ receiver in receiver(command) }]
            },
            receiving: { _ in { command in log.record(command) } })
        log.readStage = { session.machine }
        sendNested = { step in try session.send(step) }

        try session.send(.begin)

        // Both steps ran and both delivered, the nested one first. Each counted from zero.
        #expect(log.commands == [.close, .open(channel: 1)])
        #expect(log.records.map(\.stage) == [1, 1])
        #expect(session.machine == 1)

        try session.send(.reply)
        #expect(session.machine == 2)
        #expect(log.commands == [.close, .open(channel: 1), .close])
    }
}
