import Testing
import SwiftTLA

struct QuintupleValueTests {
    @Test("generated Swift transitions and TLA export preserve five heterogeneous tuple fields")
    func generatedTransitionAndFormalProjection() throws {
        var machine = QuintupleValueModel()
        #expect(machine.value == Quintuple(
            first: 0, second: false, third: "open", fourth: 1, fifth: true))
        guard case .record(let before) = machine._linkedFormal else {
            Issue.record("Expected a formal record")
            return
        }
        #expect(before.value(named: "value")
            == .tuple([.int(0), .bool(false), .string("open"), .int(1), .bool(true)]))

        try machine.send(.advance)
        #expect(machine.value == Quintuple(
            first: 1, second: false, third: "open", fourth: 2, fifth: true))
        guard case .record(let after) = machine._linkedFormal else {
            Issue.record("Expected a formal record")
            return
        }
        #expect(after.value(named: "value")
            == .tuple([.int(1), .bool(false), .string("open"), .int(2), .bool(true)]))
        #expect(try CheckedTurn(model: QuintupleValueModel.self, in: "TupleValueFixtures.swift").bundle.tla
            .contains("<<0, FALSE, \"open\", 1, TRUE>>"))
    }
}
