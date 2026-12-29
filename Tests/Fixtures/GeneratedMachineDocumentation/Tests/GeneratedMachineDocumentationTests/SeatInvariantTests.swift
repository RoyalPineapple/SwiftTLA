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
            let seat = Seat(pending: pending, booked: booked)
            #expect(seat.satisfies(.oneSeat) == one)
            #expect(seat.satisfies(.exclusiveReservation) == exclusive)
            #expect(seat.satisfiesAll == (one && exclusive))
            let active = BookableSeat(pending: pending, booked: booked)
            #expect(active.satisfies(.oneSeat) == one)
            #expect(active.satisfies(.exclusiveReservation) == exclusive)
            #expect(active.satisfiesAll == (one && exclusive))
        }
        var model = BookableSeat()
        model.book()
        #expect(model.satisfies(.oneSeat))
        model.reserve()
        #expect(!model.satisfiesAll)
        var machine = try BookableSeat.makeMachine()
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
        #expect(Seat().satisfiesAll)
        #expect(!Seat(booked: [1, 2]).satisfies(.oneSeat))
        let report = try await #check(Seat.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 1)
        #expect(report.transitions == 0)
    }

    @Test func realSettingsOnOneValue() throws {
        let state = CapacityLimit(capacity: 1, booked: [1, 2])
        let small = CapacityLimit.Configuration(capacity: 1)
        let large = CapacityLimit(capacity: 2, booked: [1, 2])
        #expect(!state.satisfies(.withinCapacity))
        #expect(large.satisfies(.withinCapacity))
        #expect(!large.satisfies(.singleBooking))
        #expect(!large.satisfiesAll)
        let machine = try CapacityLimit.makeMachine(configuration: small)
        #expect(machine.snapshot.satisfies(.withinCapacity))
        #expect(try machine.satisfiesAll)
    }
}
