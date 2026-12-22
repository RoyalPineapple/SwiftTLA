import SwiftTLA
import SwiftTLAMacros

/// An actor that connects sessions and keeps them. A session cannot leave it.
actor DeliveryWorker {
    private var session: MachineSession<EnumEffectDelivery.Machine>?
    private(set) var records: [DeliveryRecord] = []

    /// Connects a machine of `EnumEffectDelivery`: a new one, or one that another session committed.
    func connectGeneratedMachine(continuing machine: EnumEffectDelivery.Machine? = nil) throws {
        session = try (machine ?? EnumEffectDelivery.Machine.makeMachine()).connect { command, _ in
            self.record(command)
        }
    }

    func send(_ action: EnumEffectDelivery.Action) throws {
        guard let session else { throw DeliveryFixtureError.released }
        try session.send(action)
    }

    var stage: Int { session?.machine.state.stage ?? -1 }
    /// The committed machine, a Sendable value. The session itself cannot leave this actor.
    var machine: EnumEffectDelivery.Machine? { session?.machine }

    /// Ends the generated machine's session and keeps it, so that its machine stays readable.
    func close() { session?.close() }

    func release() {
        session = nil
    }

    /// The runtime traps when the caller is not on this actor.
    func record(_ command: EnumEffectDelivery.Output) {
        preconditionIsolated()
        records.append(DeliveryRecord(command: command, stage: stage, onMainThread: false))
    }
}
