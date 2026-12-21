import SwiftTLA
import SwiftTLACheckedModel
import Testing

struct ArrayMutationTests {
    @Test("Dropping a scheduled item uses the Swift index and preserves the remaining order")
    func removePosition() throws {
        for index in 0...2 {
            var machine = try ScheduledItems.Machine.makeMachine()
            var expected = [4, 5, 6]
            expected.remove(at: index)
            try machine.send(.remove(index: index))
            #expect(machine.state.items == expected)
        }
    }

    @Test("Appending an entire batch preserves duplicates and does not change the source")
    func appendBatch() throws {
        var machine = try ScheduledItems.Machine.makeMachine()
        try machine.send(.append)
        #expect(machine.state.items == [4, 5, 6, 7, 7])
        #expect(machine.state.batch == [7, 7])
    }

    @Test("Swapping the first and last item agrees with Swift array indexing")
    func swapEndpoints() throws {
        var machine = try SwappableItems.Machine.makeMachine()
        var expected = machine.state.items
        let last = expected.count - 1
        expected.swapAt(0, last)
        let successors = try machine.successors(for: .swap(last: last))
        #expect(successors.map(\.state.items) == [expected])
        try machine.send(.swap(last: last))
        #expect(machine.state.items == expected)
    }

    @Test("The swap uses one-based positions in the formal action")
    func swapFormalPositions() throws {
        let turn = try CheckedTurn(machine: SwappableItems.Machine.self, in: "ArrayMutationFixtures.swift")
        let action = try #require(turn.checked.actions.first { $0.name.swift == "swap" })
        try #require(action.body.count == 1)
        guard case .assign(let field, _, _) = action.body[0] else {
            Issue.record("Expected one assignment to the array")
            return
        }
        #expect(turn.checked.fields[field.index].name.swift == "items")
        let update = try turn.definition(turn.action("swap"))
        #expect(update.contains("items' = (LET leftIndex == 0 IN LET rightIndex == last IN "
            + "[[items EXCEPT ![rightIndex + 1] = items[leftIndex + 1]] "
            + "EXCEPT ![leftIndex + 1] = items[rightIndex + 1]])"))
    }

    #if os(macOS) || os(Linux)
    /// `swapAt` past the last item is an index out of range in the author's action, which stops the process: the check
    /// catches the stop in a child process.
    @Test("An invalid second swap index stops the process")
    func swapOutOfBounds() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            guard var machine = try? SwappableItems.Machine.makeMachine() else { return }
            _ = try? machine.step(.swap(last: machine.state.items.count))
        }
    }
    #endif
}
