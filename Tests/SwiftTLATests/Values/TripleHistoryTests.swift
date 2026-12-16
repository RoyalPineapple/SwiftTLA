import CompilerFixtures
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
        #expect(try compiledFixture(TripleHistoryModel.self, in: "TripleHistoryTests.swift").render().tlaBundle.root.tla.contains("<<0, 0, \"init\">>"))
    }
}

@TLAModel(.fixture)
private enum TripleHistoryModel {
    @_FixtureState struct State {
        var history: Triple<Int, Int, FormalString>
    }

    enum Action: String, CaseIterable, Sendable {
        case record
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TripleHistory") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                history: .value(Triple(first: 0, second: 0, third: "init")))

            Do(Action.record) {
                Assign(state.history, to: Triple.literal(state.history.first() + 1, state.history.second(), "recorded"))
            }
        }
    }
}
