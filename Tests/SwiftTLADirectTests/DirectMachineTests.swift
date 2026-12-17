import SwiftTLADirect
import Testing

@Suite("A machine changes state only when an action returns")
struct DirectMachineTests {
    @Test("A returned action replaces the state")
    func returnedActionCommits() throws {
        var machine = DirectMachine(TicketOfficeDirectModel(reserveFirst: true))
        try machine.send { try $0.begin(buyer: 1) }
        try machine.send { try $0.approve(buyer: 1) }
        #expect(machine.state == TicketOfficeDirectModel(reserveFirst: true, pending: [], booked: [1]))
    }

    @Test("A refused action leaves the state as it was")
    func refusedActionChangesNothing() throws {
        var machine = DirectMachine(TicketOfficeDirectModel(reserveFirst: true))
        try machine.send { try $0.begin(buyer: 1) }
        #expect(throws: Refused()) { try machine.send { try $0.begin(buyer: 2) } }
        #expect(machine.state == TicketOfficeDirectModel(reserveFirst: true, pending: [1], booked: []))
    }

    @Test("A write before a failure does not land")
    func failedActionDropsEarlierWrites() throws {
        var machine = DirectMachine(LimitedCounterDirectModel(count: 2, log: []))
        #expect(throws: LimitedCounterDirectModel.LimitReached.self) { try machine.send { try $0.advance() } }
        #expect(machine.state == LimitedCounterDirectModel(count: 2, log: []))
    }

    @Test("The given choices select the values of an action's oneOf calls in order")
    func choicesSelectValues() throws {
        var machine = DirectMachine(TwoCoinDirectModel())
        try machine.send(choosing: [0, 1]) { try $0.toss() }
        #expect(machine.state.heads == 1)
    }
}
