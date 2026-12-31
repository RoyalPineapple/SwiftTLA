import Testing
import SwiftTLA

struct TripleHistoryTests {
    @Test("Generated transitions preserve all three heterogeneous tuple positions")
    func generatedTransitionAndFormalProjection() throws {
        var machine = TripleHistoryModel()
        #expect(machine.history == Triple(first: 0, second: 0, third: "init"))
        guard case .record(let before) = machine._linkedFormal else {
            Issue.record("Expected a formal record")
            return
        }
        #expect(before.value(named: "history")
            == .tuple([.int(0), .int(0), .string("init")]))

        try machine.send(.record)
        #expect(machine.history == Triple(first: 1, second: 0, third: "recorded"))
        guard case .record(let after) = machine._linkedFormal else {
            Issue.record("Expected a formal record")
            return
        }
        #expect(after.value(named: "history")
            == .tuple([.int(1), .int(0), .string("recorded")]))
        let rendered = try CheckedTurn(model: TripleHistoryModel.self, in: "TupleValueFixtures.swift")
        #expect(rendered.bundle.tla.contains("<<0, 0, \"init\">>"))
    }
}
