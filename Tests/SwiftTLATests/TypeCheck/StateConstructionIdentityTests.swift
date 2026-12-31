import SwiftTLA
import Testing

struct StateConstructionIdentityTests {
    @Test("The general successor publishes every unchanged field, including optional nil")
    func preservesCompleteState() throws {
        let starts = try StateConstructionIdentityModel.initialMachines()
        var machine = try #require(starts.first)
        try #require(starts.count == 1)
        #expect(machine.status == .ready)
        #expect(machine.absent == nil)

        try machine.send(.choose)
        #expect(machine.changed == 2)
        #expect(machine.untouched == 8)
        #expect(machine.decoy == 30)
        #expect(machine.status == nil)
        #expect(machine.absent == nil)

        #expect(machine.control == 7)
        #expect(machine.otherControl == 19)
        #expect(machine.queue == [3, 5])
        let projected = try machine.formalProjection(of: machine.snapshot)
        let control = try #require(TLAStateProjection.Token(validating: "control"))
        let otherControl = try #require(TLAStateProjection.Token(validating: "otherControl"))
        let queue = try #require(TLAStateProjection.Token(validating: "queue"))
        #expect(projected.value(for: control) == .int(7))
        #expect(projected.value(for: otherControl) == .int(19))
        #expect(projected.value(for: queue) == .tuple([.int(3), .int(5)]))
    }
}
