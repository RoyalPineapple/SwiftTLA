import Observation
@_spi(Checking) import SwiftTLA

/// Start the live actor and the independent search with the same policy.
@MainActor
@Observable
final class TicketOfficeDemo {
    private var office: TicketOffice.PurchaseSession?
    private(set) var display: TicketOffice.Display?
    private(set) var reserveFirst = true
    private(set) var report: CheckReport<TicketOffice.Machine>?
    private(set) var busy = false
    private(set) var lastAction: TicketOffice.Action?

    func reset(reserveFirst: Bool) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let configuration = TicketOffice.Configuration(reserveFirst: reserveFirst)
        let fresh = try TicketOffice.PurchaseSession(configuration: configuration)
        let initial = try await fresh.display()
        let checked = try Self.check(configuration: configuration)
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
        display = try await office.display()
    }

    func isEnabled(_ action: TicketOffice.Action) -> Bool {
        !busy && display?.enabled.contains(action) == true
    }

    nonisolated static func check(configuration: TicketOffice.Configuration) throws -> CheckReport<TicketOffice.Machine> {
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
