import ModelRunSupport
import Testing

struct CompileOnlyModelFactsTests {
    @Test func aModelSendsNormally() throws {
        var machine = ModelRun(CompileOnlyModelFacts())
        try machine.send(.tick)
        #expect(machine.count == 1)
        #expect(machine.seen == [0, 1])
        #expect(machine.result == 1)
        #expect(machine.ready)
    }
}
