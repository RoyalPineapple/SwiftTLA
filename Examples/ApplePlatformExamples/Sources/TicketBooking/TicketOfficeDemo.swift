import Observation
import SwiftTLA

/// Start the live actor and the independent search with the same policy.
@MainActor
@Observable
final class TicketOfficeDemo {
    private var office: TicketOffice.PurchaseSession?
    private(set) var display: TicketOffice.Display?
    private(set) var reserveFirst = true
    private(set) var report: NativeCheckReport<TicketOffice.Machine>?
    private(set) var busy = false
    private(set) var lastAction: TicketOffice.Action?
    // A manual action can follow the witness or leave it. Only a matching prefix can continue.
    private(set) var traceIndex: Int?

    private var nextTransition: CounterexampleTransitions<TicketOffice.Machine>.Element? {
        guard case .counterexample(let witness) = report?.outcome,
              let index = traceIndex, witness.transitions.indices.contains(index + 1) else { return nil }
        return witness.transitions[index + 1]
    }

    var nextReplayAction: TicketOffice.Action? { nextTransition?.action }

    func reset(reserveFirst: Bool) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let configuration = TicketOffice.Configuration(reserveFirst: reserveFirst)
        let fresh = try TicketOffice.PurchaseSession(configuration: configuration)
        let initial = try await fresh.display()
        let checked = try Self.check(configuration: configuration)
        if case .counterexample(let witness) = checked.outcome {
            guard let start = witness.trace.first, start.action == nil, start.state == initial.snapshot else {
                throw ExplorationError.replayMismatch(step: 0)
            }
            traceIndex = 0
        } else {
            traceIndex = nil
        }
        self.reserveFirst = reserveFirst
        report = checked
        office = fresh
        display = initial
        lastAction = nil
    }

    func send(_ action: TicketOffice.Action) async throws {
        guard !busy, let office else { return }
        busy = true
        defer { busy = false }
        try await office.send(action)
        lastAction = action
        let current = try await office.display()
        display = current
        guard let step = nextTransition, action == step.action else {
            traceIndex = nil
            return
        }
        guard current.snapshot == step.after else {
            traceIndex = nil
            throw ExplorationError.replayMismatch(step: step.id)
        }
        traceIndex = step.id
    }

    func isEnabled(_ action: TicketOffice.Action) -> Bool {
        !busy && display?.enabled.contains(action) == true
    }

    nonisolated static func check(configuration: TicketOffice.Configuration) throws -> NativeCheckReport<TicketOffice.Machine> {
        let start = try TicketOffice.Machine.makeMachine(configuration: configuration)
        // A sold seat is a valid stopping point. Search for a second owner.
        return try start.checkReport(properties: [.oneSeat], checkDeadlock: false, maximumStates: 32)
    }
}

extension TicketOffice {
    /// A read-only view of one actor turn, including which buttons are available.
    struct Display: Sendable {
        let snapshot: Machine.Snapshot
        var state: State { snapshot.state }
        let enabled: [Action]
    }
}
