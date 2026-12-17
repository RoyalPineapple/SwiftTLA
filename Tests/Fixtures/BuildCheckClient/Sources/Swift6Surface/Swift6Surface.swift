import SwiftTLA
import TicketBooking

struct SurfaceFailure: Error {
    let contract: String
}

func expect(_ condition: Bool, _ contract: String) throws {
    guard condition else { throw SurfaceFailure(contract: contract) }
}

@MainActor
final class SeatScreen {
    private var machine: SeatPrices.Machine

    init() throws { machine = try SeatPrices.Machine.makeMachine() }

    var sold: SeatPrices.Seats { machine.state.sold }

    func sell(_ seat: Int) throws { try machine.send(.sell(seat: seat)) }
}

actor SeatLedger {
    private var machine: SeatPrices.Machine

    init(_ start: SeatPrices.State) throws { machine = try SeatPrices.Machine.makeMachine(start) }

    func send(_ action: SeatPrices.Action) throws -> SeatPrices.State {
        try machine.send(action)
        return machine.state
    }
}

@main
struct Swift6Surface {
    static func main() async throws {
        try initializers()
        try await isolation()
        let owners = try await Task.detached { try replayDoubleBooking() }.value
        try expect(owners == [1, 2], "public replay reproduces both bookings")
        print("Swift 6 client surface passed")
    }

    static func initializers() throws {
        typealias Machine = SeatPrices.Machine
        let preferred = try Machine.makeMachine()
        try expect(preferred.state == SeatPrices.initial, "the authored start is the default")
        let offers = try Machine.initialMachines().map(\.state.offer)
        try expect(offers.sorted() == [1, 2], "every legal start remains available")
        let selected = try Machine.makeMachine(start(offer: 1))
        try expect(selected.state.offer == 1, "a legal typed start is accepted")
        do {
            _ = try Machine.makeMachine(start(offer: 3))
            throw SurfaceFailure(contract: "a start outside the domain is refused")
        } catch GeneratedMachineError.invalidInitialState {
            // 3 is outside the offer's domain.
        }
        let aliased: SeatPrices.Prices = selected.state.prices
        try expect(aliased == [1: 10, 2: 20], "an aliased field keeps its authored type")
    }

    static func isolation() async throws {
        let screen = try await SeatScreen()
        try await screen.sell(1)
        try expect(await screen.sold == [1], "the main actor owns a machine")

        let ledger = try SeatLedger(start(offer: 1))
        let repriced = try await ledger.send(.reprice)
        try expect(repriced.prices == [1: 1, 2: 20], "an application actor owns a machine")

        let generated = try SeatPrices.Machine.Actor(start(offer: 2))
        try await generated.send(.reprice)
        let state = await generated.state
        try expect(state.prices == [1: 2, 2: 20], "the generated actor starts from a typed state")
    }

    static func start(offer: Int) -> SeatPrices.State {
        .init(prices: [1: 10, 2: 20], sold: [], offer: offer)
    }

    static func replayDoubleBooking() throws -> Set<Int> {
        let configuration = TicketOffice.Configuration(reserveFirst: false)
        let scenario = TicketOffice.Machine.ValidationScenario.run(
            "ticket", configuration: configuration, checking: [.oneSeat], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 32, stateComparison: .exact)
        guard case .counterexample(let witness) = report.outcome,
              let location = witness.invariantLocation(for: .oneSeat), location.file.hasSuffix("TicketOffice.swift") else {
            throw SurfaceFailure(contract: "the violation names the authored invariant")
        }
        let start = try TicketOffice.Machine.makeMachine(configuration: configuration)
        guard let replay = try witness.replay(from: start).publicSendEvidence, replay.stepCount == 4 else {
            throw SurfaceFailure(contract: "the witness replays through public send")
        }
        return replay.machine.state.booked
    }
}
