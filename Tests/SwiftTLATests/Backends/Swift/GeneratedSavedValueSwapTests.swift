import ModelRunSupport
import Testing
import SwiftTLA

struct GeneratedSavedValueSwapTests {
    @Test("Saved values preserve a swap in an ordered atomic step")
    func generatedMachineSwapsValues() throws {
        var machine = ModelRun(GeneratedSavedValueSwap())

        let transitionBefore = machine
        try machine.step(.swap)

        #expect(transitionBefore.left == 1)
        #expect(transitionBefore.right == 2)
        #expect(machine.left == 2)
        #expect(machine.right == 1)
    }

}
