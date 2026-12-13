import Foundation
import SwiftTLA

struct AccessoryResetDemo {
    typealias Machine = AccessoryResetPair.Machine
    typealias Interleaving = AccessoryResetPair.Interleaving
    typealias Report = NativeCheckReport<Interleaving>

    static let stateLimit = 128

    private(set) var machine: Machine
    private(set) var lastCheck: Report?

    init() throws {
        machine = try Machine.makeMachine()
    }

    var canReplay: Bool { replayableWitness != nil }

    var canInstallResetNotice: Bool {
        (try? machine.isEnabled(.hub(.installResetNotice))) == true
    }

    mutating func check() throws {
        lastCheck = try machine.checkReport(properties: [.AccessoryNeedsPower],
            checkDeadlock: false, maximumStates: Self.stateLimit)
    }

    mutating func send(_ action: Machine.Action) throws {
        try machine.send(action)
    }

    static func failureMessage(_ error: any Error, sending action: Machine.Action?) -> String? {
        guard !(error is CancellationError) else { return nil }
        let reason: String
        switch error {
        case PairedMachineError.undeliveredMessage:
            reason = "Delivery rejected. Both participants kept their previous state."
        case let evaluation as NativeMachineEvaluationError:
            reason = evaluation.description
        default:
            reason = error.localizedDescription
        }
        return action.map { "Sending \($0) failed. \(reason)" } ?? reason
    }

    mutating func replayFailure() throws {
        guard let witness = replayableWitness else { throw ReplayError.noCurrentWitness }
        let replay = try witness.replay(from: machine.interleaving)
        // The app delivers the request during connect. The checked interleaving
        // can place power-on on either side of the enqueue before that delivery.
        let actions: [Machine.Action] = [.hub(.powerOn), .accessory(.connect), .hub(.reset)]
        var next = machine
        for action in actions { try next.send(action) }
        guard next.interleaving.snapshot == replay.machine.snapshot else { throw ReplayError.differentArrival }
        machine = next
    }

    private var replayableWitness: SafetyCounterexample<Interleaving>? {
        guard case .counterexample(let witness)? = lastCheck?.outcome else { return nil }
        let transitions = witness.transitions
        guard !transitions.isEmpty,
              transitions.initialSnapshot == machine.interleaving.snapshot else { return nil }
        return witness
    }

    private enum ReplayError: LocalizedError {
        case noCurrentWitness
        case differentArrival

        var errorDescription: String? {
            switch self {
            case .noCurrentWitness: "This state has no checked transition sequence to replay."
            case .differentArrival: "The public actions reached a different snapshot than the checked replay."
            }
        }
    }
}
