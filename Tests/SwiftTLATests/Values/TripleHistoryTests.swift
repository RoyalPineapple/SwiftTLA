import Testing
import SwiftTLA
import SwiftTLAMacros

struct TripleHistoryTests {
    @Test("Generated transitions preserve all three heterogeneous tuple positions")
    func generatedTransitionAndFormalProjection() throws {
        var machine = try TripleHistoryModel.Machine.makeMachine()
        #expect(machine.state.history == Triple(first: 0, second: 0, third: "init"))
        let token = try #require(TLAStateProjection.Token(validating: "history"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token)
            == .tuple([.int(0), .int(0), .string("init")]))

        try machine.send(.record)
        #expect(machine.state.history == Triple(first: 1, second: 0, third: "recorded"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token)
            == .tuple([.int(1), .int(0), .string("recorded")]))
        let rendered = try compiledFixture(TripleHistoryModel.self, in: "TripleHistoryTests.swift").render()
        #expect(rendered.tlaBundle.root.tla.contains("<<0, 0, \"init\">>"))
    }
}

@TLAModel(named: "TripleHistory")
struct TripleHistoryModel {
    private(set) var history: Triple<Int, Int, String> = Triple(first: 0, second: 0, third: "init")

    @Action("record") mutating func record() {
        history = Triple(first: history.first + 1, second: history.second, third: "recorded")
    }
}
