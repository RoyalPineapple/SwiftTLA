import SwiftTLA
import SwiftTLAMacros

/// A receiver protocol with no actor of its own. A session calls it on the session's actor.
@TLAEffects
protocol SignalEffects: Sendable {
    func raise(level: Int)
}

/// Passes a request to the worker without a hop. `assumeIsolated` traps when the caller is not on the worker.
struct SignalForwarder: SignalEffects {
    let worker: DeliveryWorker

    func raise(level: Int) { worker.assumeIsolated { $0.record(.open(channel: level)) } }
}

/// An actor that connects sessions and keeps them. A session cannot leave it.
actor DeliveryWorker {
    typealias Respond = @Sendable (EnumEffectDelivery.Action) async throws -> Void

    private var session: TransitionEffectSession<EnumEffectDelivery.Machine, EnumEffectDelivery.Action, DeliveryCommandRequests>?
    private var counter: TransitionEffectSession<Int, DeliveryStep, DeliveryCommandRequests>?
    private var signals: TransitionEffectSession<Int, DeliveryStep, SignalEffectsRequests>?
    private(set) var records: [DeliveryRecord] = []
    private(set) var steps = 0

    /// Connects the generated machine of `EnumEffectDelivery`. Returns the closure its receiver was given.
    func connectGeneratedMachine() throws -> Respond {
        var respond: Respond?
        session = try EnumEffectDelivery.Machine.makeMachine().connect { send in
            respond = send
            return { command in self.record(command) }
        }
        guard let respond else { throw DeliveryFixtureError.noSendClosure }
        return respond
    }

    /// Connects a counter by hand, so that the step itself can prove where it runs.
    /// `count` is the machine to start from: zero, or the machine of another session, copied.
    func connectCounter(startingAt count: Int = 0) throws -> @Sendable (DeliveryStep) async throws -> Void {
        var respond: (@Sendable (DeliveryStep) async throws -> Void)?
        counter = .connect(
            machine: count,
            performing: { count, _ in
                self.countStep()
                count += 1
                return []
            },
            receiving: { send in
                respond = send
                return { command in self.record(command) }
            })
        guard let respond else { throw DeliveryFixtureError.noSendClosure }
        return respond
    }

    /// Connects a session whose receiver is a protocol value. Each step raises its own number, then the next.
    func connectSignals() {
        signals = .connect(
            machine: 0,
            performing: { count, _ in
                count += 1
                return try [count, count + 1].map { level in
                    try SignalEffectsRequests.prepare(.init(signature: "raise(level:)", arguments: [.integer(level)]))
                }
            },
            receiving: { _ in SignalForwarder(worker: self) })
    }

    func send(_ action: EnumEffectDelivery.Action) throws {
        guard let session else { throw DeliveryFixtureError.released }
        try session.send(action)
    }

    func sendCounter(_ step: DeliveryStep) throws {
        guard let counter else { throw DeliveryFixtureError.released }
        try counter.send(step)
    }

    func sendSignals(_ step: DeliveryStep) throws {
        guard let signals else { throw DeliveryFixtureError.released }
        try signals.send(step)
    }

    var stage: Int { session?.machine.state.stage ?? -1 }
    var count: Int { counter?.machine ?? -1 }

    func release() {
        session = nil
        counter = nil
        signals = nil
    }

    /// The runtime traps when the caller is not on this actor.
    func record(_ command: DeliveryCommand) {
        preconditionIsolated()
        records.append(DeliveryRecord(command: command, stage: stage, onMainThread: false))
    }

    private func countStep() {
        preconditionIsolated()
        steps += 1
    }
}
