import SwiftTLA
import Testing

/// A handler must not send: a send made while the session is still running throws and changes nothing, as the engine
/// model `LiveExecution` decides (`sessionAdmission(connected:running:)`). The run in progress goes on.
@MainActor
struct ReentrantEffectSendTests {
    private let begun: [EnumEffectDelivery.Output] = [.open(channel: 0), .label(name: "ready", urgent: true), .close]

    @Test("a handler that sends gets an error, and the outer send delivers the rest of its requests")
    func sendInsideAHandlerIsRefused() throws {
        let session = try EffectDeliverySession.connect()
        let send = session.send
        var nested: [Result<Void, any Error>] = []
        // `reply` is enabled once `begin` is committed: only the rule refuses it.
        session.log.onDelivery = { command in
            guard command == .open(channel: 0) else { return }
            nested.append(Result { try send(.reply) })
        }

        try session.send(.begin)

        #expect(nested.count == 1)
        #expect(throws: MachineRunError.sendInsideHandler) { try nested[0].get() }
        #expect(session.log.commands == begun)
        #expect(session.log.records.map(\.stage) == [1, 1, 1])
        #expect(try session.state().stage == 1)

        // The session is idle again: the next send is an ordinary one.
        try session.send(.reply)
        #expect(session.log.commands == begun + [.close])
        #expect(try session.state().stage == 2)
    }

    @Test("every send from a handler is refused, also one the machine could not take")
    func everySendInsideAHandlerIsRefused() throws {
        let session = try EffectDeliverySession.connect()
        let send = session.send
        var nested: [Result<Void, any Error>] = []
        session.log.onDelivery = { _ in nested.append(Result { try send(.begin) }) }

        try session.send(.begin)

        #expect(nested.count == 3)
        for attempt in nested {
            #expect(throws: MachineRunError.sendInsideHandler) { try attempt.get() }
        }
        #expect(session.log.commands == begun)
        #expect(try session.state().stage == 1)
    }

    @Test("a session closed inside a handler delivers the rest of that send and refuses every later send")
    func closeInsideAHandlerRefusesLaterSends() throws {
        let session = try EffectDeliverySession.connect()
        let close = session.close
        session.log.onDelivery = { command in
            guard command == .open(channel: 0) else { return }
            close()
        }

        try session.send(.begin)

        // The send in flight keeps its handler, so its other two requests arrive.
        #expect(session.log.commands == begun)
        #expect(throws: CancellationError.self) { try session.send(.reply) }
        #expect(try session.state().stage == 1)
    }
}
