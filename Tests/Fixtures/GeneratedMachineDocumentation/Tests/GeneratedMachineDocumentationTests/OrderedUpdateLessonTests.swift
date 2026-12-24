import SwiftTLA
import Testing

struct OrderedUpdateLessonTests {
    @Test("Saving either field preserves its pre-write value")
    func capturesPreserveAValueAcrossAWritingStep() throws {
        let start = try OrderedUpdateLesson.Machine.makeMachine()
        var copy = start
        try copy.send(.copy)
        #expect(copy.state.left == 2 && copy.state.right == 2)

        for action in [OrderedUpdateLesson.Action.swapSavingLeft, .swapSavingRight] {
            var swap = start
            try swap.send(action)
            #expect(swap.state.left == 2 && swap.state.right == 1)
        }
    }

    @Test("Two enabled alternatives differ from priority and a guard that says no leaves the state unchanged")
    func priorityAndRefusal() throws {
        var machine = try OrderedUpdateLesson.Machine.makeMachine()
        let before = machine.snapshot
        let choices = try machine.successors(for: .alternatives)
        #expect(choices.map(\.state.left).sorted() == [3, 4])
        var stepped = machine
        #expect(throws: GeneratedMachineError.ambiguousAction) { try stepped.step(.alternatives) }
        #expect(stepped.snapshot == before)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "right < left does not hold")) { try machine.send(.refused) }
        #expect(machine.snapshot == before)
        try machine.send(.priority)
        #expect(machine.state.left == 3 && machine.state.right == 2)
    }
}
