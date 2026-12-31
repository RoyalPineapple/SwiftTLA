import Testing
@testable import SwiftTLA

struct NestedProcedureArgumentsTests {
    @Test func aNestedProcedurePassesItsShadowedArgumentToTheStep() throws {
        let start = try NestedProcedureArguments(configuredWith: .init())
        #expect(try start.enabledActions() == [.put])
        let successors = try start.successors(for: .put)
        try #require(successors.count == 1)
        let checked = try #require(successors.first)
        #expect(checked.number == 16)

        var machine = start
        try machine.step(.put)
        #expect(machine.snapshot == checked.snapshot)
        #expect(machine.number == 16)
        #expect(try machine.enabledActions() == [.record])
        try machine.step(.record)
        #expect(machine.number == 17)
        #expect(try machine.enabledActions() == [.Terminating])
    }
}
