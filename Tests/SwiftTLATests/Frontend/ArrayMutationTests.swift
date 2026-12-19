import SwiftTLA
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
        let source = try syntaxSource(SwappableItems.self, in: "ArrayMutationFixtures.swift")
        let action = try #require(source.sourceAtomicSteps.first)
        #expect(action.model.statements == [.set(target: .root("items"),
            value: .tupleSwapping(.variable("items"), .int(1), .add(.variable("last"), .int(1))))])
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
