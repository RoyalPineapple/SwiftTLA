import Testing
import SwiftTLA
import SwiftTLAMacros

struct TripleHistoryTests {
    @Test("Generated transitions preserve all three heterogeneous tuple positions")
    func generatedTransitionAndFormalProjection() throws {
        var machine = try TripleHistoryModel.makeMachine()
        #expect(machine.state.history == Triple(first: 0, second: 0, third: "init"))
        let token = try #require(TLAStateProjection.Token(validating: "history"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token)
            == .tuple([.int(0), .int(0), .string("init")]))

        try machine.send(.record)
        #expect(machine.state.history == Triple(first: 1, second: 0, third: "recorded"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token)
            == .tuple([.int(1), .int(0), .string("recorded")]))
        #expect(try compiledFixture(TripleHistoryModel.self, in: "TripleHistoryTests.swift").render().tlaBundle.root.tla.contains("<<0, 0, \"init\">>"))
    }
}

@TLAModel
private struct TripleHistoryModel {
    enum Step: String, CaseIterable { case record }

    static var spec: TLASpec {
        #spec("TripleHistory") { scope in
            let history = scope.sharedVar(initial: Triple(first: 0, second: 0, third: "init"))
            Do(Step.record) {
                Assign(history, to: Triple.literal(history.first() + 1, history.second(), "recorded"))
            }
        }
    }
}
