@testable import GeneratedMachineDocumentation
import Testing

struct NestedConditionalClientTests {
    @Test("The installed macro executes all eighteen authored conditions before writing the leaf",
          arguments: Array(0...18))
    func preservesEveryConditional(depth: Int) throws {
        var machine = try NestedConditionals.Machine.makeMachine(.init(depth: depth, value: 0))
        try machine.send(.advance)
        #expect(machine.state.depth == depth)
        #expect(machine.state.value == (depth == 18 ? 42 : 0))
        #expect(try machine.enabledActions() == [.Terminating])
    }
}
