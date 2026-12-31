import Testing
import SwiftTLA

@Suite struct NativeSupportBindingTests {
    @Test("Generated initialization retains library behavior under caller overloads")
    func retainsLibraryInitialMeaningUnderCallerOverloads() throws {
        #expect(try NativeSupportBindingModel.initialMachines().count == 1)
        var machine = try NativeSupportBindingModel(configuredWith: .init())
        #expect(machine.seed == 0 && machine.count == 1)
        #expect(machine.minimum == Int.min)
        let selected = try NativeSupportBindingModel(validating: machine)
        #expect(selected.snapshot == machine.snapshot)
        let recorded = try #require(try machine._recordedConfiguration())
        #expect(recorded.entries.isEmpty)
        let count = try #require(TLAStateProjection.Token(validating: "count"))
        let projection = try machine.formalProjection(of: machine.snapshot)
        #expect(projection.value(for: count) == .int(1))
        try machine.step(.advance)
        #expect(machine.count == 2)
        let invalid = machine
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            _ = try NativeSupportBindingModel(validating: invalid)
        }
    }
}
