import Observation
import SwiftTLA

/// Start the live actor and the independent search with the same policy.
@MainActor
@Observable
final class TicketOfficeDemo {
    private var office: TicketOffice.Machine.Actor?
    private(set) var display: TicketOffice.Display?
    private(set) var reserveFirst = true
    private(set) var report: NativeCheckReport<TicketOffice.Machine>?
    private(set) var busy = false
    private(set) var lastAction: TicketOffice.Action?
    // A manual action can follow the witness or leave it. Only a matching prefix can continue.
    private(set) var traceIndex: Int?

    var nextReplayAction: TicketOffice.Action? {
        guard case .counterexample(let witness) = report?.outcome,
              let index = traceIndex, witness.trace.indices.contains(index + 1) else { return nil }
        return witness.trace[index + 1].action
    }

    func reset(reserveFirst: Bool) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let configuration = TicketOffice.Configuration(reserveFirst: reserveFirst)
        let fresh = try TicketOffice.Machine.Actor(configuration: configuration)
        let initial = try await fresh.display()
        let checked = try Self.check(configuration: configuration)
        if case .counterexample(let witness) = checked.outcome {
            guard let start = witness.trace.first, start.action == nil, start.state.state == initial.state else {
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
        guard let index = traceIndex, action == nextReplayAction,
              case .counterexample(let witness) = report?.outcome else {
            traceIndex = nil
            return
        }
        guard current.state == witness.trace[index + 1].state.state else {
            traceIndex = nil
            throw ExplorationError.replayMismatch(step: index + 1)
        }
        traceIndex = index + 1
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
        let state: State
        let enabled: [Action]
    }
}

extension TicketOffice.Machine.Actor {
    func display() throws -> TicketOffice.Display {
        .init(state: state, enabled: try enabledActions())
    }
}
