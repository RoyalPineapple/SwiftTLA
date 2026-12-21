import GeneratedMachineDocumentation
import SwiftTLA
import SwiftTLATesting
import Testing

struct SeatInvariantTests {
    @Test func handPickedValues() throws {
        let cases: [(Set<Int>, Set<Int>, Bool, Bool)] = [
            ([], [], true, true), ([], [1], true, true), ([1, 2], [], true, false),
            ([1], [2], true, false), ([], [1, 2], false, false)
        ]
        for (pending, booked, one, exclusive) in cases {
            let seat = Seat.State(pending: pending, booked: booked)
            #expect(seat.satisfies(.oneSeat) == one)
            #expect(seat.satisfies(.exclusiveReservation) == exclusive)
            #expect(seat.satisfiesAll == (one && exclusive))
            let active = BookableSeat.State(pending: pending, booked: booked)
            #expect(active.satisfies(.oneSeat) == one)
            #expect(active.satisfies(.exclusiveReservation) == exclusive)
            #expect(active.satisfiesAll == (one && exclusive))
        }
        var model = BookableSeat()
        model.book()
        #expect(model.satisfies(.oneSeat))
        model.reserve()
        #expect(!model.satisfiesAll)
        var machine = try BookableSeat.Machine.makeMachine()
        try machine.send(.book)
        let sold = machine.snapshot
        #expect(try sold.satisfies(.oneSeat))
        #expect(try machine.satisfiesAll)
        try machine.send(.reserve)
        #expect(try !machine.satisfies(.exclusiveReservation))
        #expect(try !machine.snapshot.satisfiesAll)
        #expect(try sold.satisfiesAll)
    }

    @Test func unreachableDoubleSale() async throws {
        #expect(Seat.State().satisfiesAll)
        #expect(!Seat.State(booked: [1, 2]).satisfies(.oneSeat))
        let report = try await #check(Seat.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 1)
        #expect(report.transitions == 0)
    }

    @Test func realSettingsOnOneValue() throws {
        let state = CapacityLimit.State(booked: [1, 2])
        let small = CapacityLimit.Configuration(capacity: 1)
        let large = CapacityLimit.Configuration(capacity: 2)
        #expect(!state.satisfies(.withinCapacity, configuration: small))
        #expect(state.satisfies(.withinCapacity, configuration: large))
        #expect(!state.satisfies(.singleBooking, configuration: large))
        #expect(!state.satisfiesAll(configuration: large))
        let machine = try CapacityLimit.Machine.makeMachine(configuration: small)
        #expect(try machine.snapshot.satisfies(.withinCapacity, configuration: small))
        #expect(try machine.satisfiesAll)
    }
}
