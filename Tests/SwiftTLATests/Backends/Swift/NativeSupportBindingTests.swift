import Testing
import SwiftTLA

@Suite struct NativeSupportBindingTests {
    @Test("Generated initialization retains library behavior under caller overloads")
    func retainsLibraryInitialMeaningUnderCallerOverloads() throws {
        #expect(try NativeSupportBindingModel.Machine.initialMachines().count == 1)
        var machine = try NativeSupportBindingModel.Machine.makeMachine()
        #expect(machine.state.seed == 0 && machine.state.count == 1)
        #expect(machine.state.minimum == Int.min)
        let selected = try NativeSupportBindingModel.Machine.makeMachine(machine.state)
        #expect(selected.snapshot == machine.snapshot)
        let recorded = try #require(try machine._recordedConfiguration())
        #expect(recorded.entries.isEmpty)
        let count = try #require(TLAStateProjection.Token(validating: "count"))
        let projection = try machine.formalProjection(of: machine.snapshot)
        #expect(projection.value(for: count) == .int(1))
        try machine.step(.advance)
        #expect(machine.state.count == 2)
        let invalid = machine.state
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            _ = try NativeSupportBindingModel.Machine.makeMachine(invalid)
        }
    }
}
