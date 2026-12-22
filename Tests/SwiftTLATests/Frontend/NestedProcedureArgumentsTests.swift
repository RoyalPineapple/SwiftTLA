import Testing
@testable import SwiftTLA

struct NestedProcedureArgumentsTests {
    @Test func aNestedProcedurePassesItsShadowedArgumentToTheStep() throws {
        let start = try NestedProcedureArguments.Machine.makeMachine()
        #expect(try start.enabledActions() == [.put])
        let successors = try start.successors(for: .put)
        try #require(successors.count == 1)
        let checked = try #require(successors.first)
        #expect(checked.state.number == 16)

        var machine = start
        try machine.step(.put)
        #expect(machine.snapshot == checked.snapshot)
        #expect(machine.state.number == 16)
        #expect(try machine.enabledActions() == [.record])
        try machine.step(.record)
        #expect(machine.state.number == 17)
        #expect(try machine.enabledActions() == [.Terminating])
    }
}
