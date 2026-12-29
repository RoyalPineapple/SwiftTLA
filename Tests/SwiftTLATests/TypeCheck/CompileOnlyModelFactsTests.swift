import ModelRunSupport
import Testing

struct CompileOnlyModelFactsTests {
    @Test func aModelSendsNormally() throws {
        var machine = ModelRun(CompileOnlyModelFacts())
        try machine.send(.tick)
        #expect(machine.state.count == 1)
        #expect(machine.state.seen == [0, 1])
        #expect(machine.state.result == 1)
        #expect(machine.state.ready)
    }
}
