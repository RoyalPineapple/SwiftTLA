import Testing
@testable import SwiftTLA

@Suite("Conditional step proof input")
struct ConditionalStepProofTests {

    @Test("A conditional branch reads the value written earlier in its atomic step")
    func generatedConditionalBranches() throws {
        let initial = try ConditionalStepProofModel.Machine.initialMachines()
        #expect(initial.count == 2)
        for machine in initial {
            let successors = try machine.successors(for: .choose)
            #expect(successors.count == 1)
            let successor = try #require(successors.first)
            #expect(successor.state.value == (machine.state.chooseFirst ? 2 : 1))
            #expect(successor.state.chooseFirst == !machine.state.chooseFirst)
            #expect(try !successor.isEnabled(.choose))
        }
        let turn = try CheckedTurn(machine: ConditionalStepProofModel.Machine.self, in: "ConditionalStepProofFixtures.swift")
        let step = try turn.definition("choose")
        #expect(step.contains("IF ~chooseFirst THEN"))
        #expect(step.contains("value' = 1"))
        #expect(step.contains("value' = 2"))
    }
}
