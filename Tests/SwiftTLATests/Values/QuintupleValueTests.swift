import CompilerFixtures
import Testing
import SwiftTLA
import SwiftTLAMacros

struct QuintupleValueTests {
    @Test("generated Swift transitions and TLA export preserve five heterogeneous tuple fields")
    func generatedTransitionAndFormalProjection() throws {
        var machine = try QuintupleValueModel.Machine.makeMachine()
        let token = try #require(TLAStateProjection.Token(validating: "value"))
        #expect(machine.state.value == Quintuple(
            first: 0, second: false, third: "open", fourth: 1, fifth: true))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token)
            == .tuple([.int(0), .bool(false), .string("open"), .int(1), .bool(true)]))

        try machine.send(.advance)
        #expect(machine.state.value == Quintuple(
            first: 1, second: false, third: "open", fourth: 2, fifth: true))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token)
            == .tuple([.int(1), .bool(false), .string("open"), .int(2), .bool(true)]))
        #expect(try compiledFixture(QuintupleValueModel.self, in: "QuintupleValueTests.swift").render().tlaBundle.root.tla
            .contains("<<0, FALSE, \"open\", 1, TRUE>>"))
    }
}

@TLAModel(.fixture)
private enum QuintupleValueModel {
    @_FixtureState struct State {
        var value: Quintuple<Int, Bool, FormalString, Int, Bool>
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "QuintupleValue") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .value(Quintuple(
                first: 0, second: false, third: "open", fourth: 1, fifth: true)))

            Do(Action.advance) {
                Assign(state.value, to: Quintuple.literal(
                    state.value.first() + 1, state.value.second(), state.value.third(),
                    state.value.fourth() + 1, state.value.fifth()))
            }
        }
    }
}
