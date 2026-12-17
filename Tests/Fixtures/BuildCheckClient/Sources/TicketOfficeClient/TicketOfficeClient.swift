import SwiftTLA
import TicketBooking

/// The application's own actor. It ships without any checker.
actor TicketCounter {
    private var machine: TicketOffice.Machine

    init() throws {
        machine = try TicketOffice.Machine.makeMachine(configuration: .init(reserveFirst: true))
    }

    func sell(to buyer: Int) throws -> Set<Int> {
        try machine.send(.begin(buyer: buyer))
        try machine.send(.approve(buyer: buyer))
        return machine.state.booked
    }
}

@main
struct TicketOfficeClient {
    static func main() async throws {
        let owners = try await TicketCounter().sell(to: 1)
        print("Seat sold to \(owners.sorted())")
    }
}
