import Testing
import SwiftTLA
import SwiftTLAMacros

struct QuintupleValueTests {
    @Test("generated Swift transitions and TLA export preserve five heterogeneous tuple fields")
    func generatedTransitionAndFormalProjection() throws {
        var machine = try QuintupleValueModel.makeMachine()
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

@TLAModel
private struct QuintupleValueModel {
    enum Step: String, CaseIterable { case advance }

    static var spec: TLASpec {
        #spec("QuintupleValue") { scope in
            let value = scope.sharedVar(initial: Quintuple(
                first: 0, second: false, third: "open", fourth: 1, fifth: true))
            Do(Step.advance) {
                Assign(value, to: Quintuple.literal(
                    value.first() + 1, value.second(), value.third(),
                    value.fourth() + 1, value.fifth()))
            }
        }
    }
}
