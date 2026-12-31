import Testing
@testable import SwiftTLA

struct MachineWordTests {
    @Test("A step reads where its process stands, and an invariant reads that the process finished")
    func finishedPosition() throws {
        var machine = try FinishedPositionModel(configuredWith: .init())
        for _ in 0..<3 { try machine.step(.tick) }
        try machine.step(.close)
        #expect(machine.count == 2)
        // The default position is the first step. `close` sees `.close` only from the machine's program counter.
        #expect(machine.closedAtClose)
        #expect(try machine.violatedInvariants(atLevel: 5).isEmpty)

        let graph = try ReachabilityGraph(initialMachines: FinishedPositionModel.initialMachines(), maximumStates: 10)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 5)
    }

    @Test("An action asks isEnabled about another action from the state its step starts in")
    func enablednessInAnAction() throws {
        var machine = try EnabledTicketModel(configuredWith: .init())
        try machine.step(.watch)
        #expect(machine.watched == 1)
        try machine.step(.take(ticket: 2))
        #expect(try machine.isEnabled(.watch))
        try machine.step(.take(ticket: 1))
        #expect(try !machine.isEnabled(.watch))
        let before = machine
        #expect(throws: Refusal(reason: "watched < 2 && isEnabled(.action(.take(ticket: 1))) && !isEnabled(.action(.take(ticket: 3))) does not hold")) {
            try machine.step(.watch)
        }
        #expect(throws: Refusal(reason: "!taken.contains(ticket) does not hold")) { try machine.step(.take(ticket: 1)) }
        #expect(machine == before)

        // Ticket 1 free or taken, ticket 2 free or taken, and zero to two watches: every combination is reachable.
        let graph = try ReachabilityGraph(initialMachines: EnabledTicketModel.initialMachines(), maximumStates: 20)
        #expect(graph.transitions.count == 12)
    }
}
