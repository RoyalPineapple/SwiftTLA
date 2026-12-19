import SwiftTLA
import Testing

struct StateConstructionIdentityTests {
    @Test("The general successor publishes every unchanged field, including optional nil")
    func preservesCompleteState() throws {
        let starts = try StateConstructionIdentityModel.Machine.initialMachines()
        var machine = try #require(starts.first)
        try #require(starts.count == 1)
        #expect(machine.state.status == .ready)
        #expect(machine.state.absent == nil)

        try machine.send(.choose)
        #expect(machine.state.changed == 2)
        #expect(machine.state.untouched == 8)
        #expect(machine.state.decoy == 30)
        #expect(machine.state.status == nil)
        #expect(machine.state.absent == nil)

        #expect(machine.state.control == 7)
        #expect(machine.state.otherControl == 19)
        #expect(machine.state.queue == [3, 5])
        let projected = try machine.formalProjection(of: machine.snapshot)
        let control = try #require(TLAStateProjection.Token(validating: "control"))
        let otherControl = try #require(TLAStateProjection.Token(validating: "otherControl"))
        let queue = try #require(TLAStateProjection.Token(validating: "queue"))
        #expect(projected.value(for: control) == .int(7))
        #expect(projected.value(for: otherControl) == .int(19))
        #expect(projected.value(for: queue) == .tuple([.int(3), .int(5)]))
    }
}
