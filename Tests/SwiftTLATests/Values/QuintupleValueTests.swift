import ModelRunSupport
import Testing
import SwiftTLA

struct QuintupleValueTests {
    @Test("generated Swift transitions and TLA export preserve five heterogeneous tuple fields")
    func generatedTransitionAndFormalProjection() throws {
        var machine = ModelRun(QuintupleValueModel())
        #expect(machine.state.value == Quintuple(
            first: 0, second: false, third: "open", fourth: 1, fifth: true))
        #expect(machine.formal("value")
            == .tuple([.int(0), .bool(false), .string("open"), .int(1), .bool(true)]))

        try machine.send(.advance)
        #expect(machine.state.value == Quintuple(
            first: 1, second: false, third: "open", fourth: 2, fifth: true))
        #expect(machine.formal("value")
            == .tuple([.int(1), .bool(false), .string("open"), .int(2), .bool(true)]))
        #expect(try CheckedTurn(model: QuintupleValueModel.self, in: "TupleValueFixtures.swift").bundle.tla
            .contains("<<0, FALSE, \"open\", 1, TRUE>>"))
    }
}
