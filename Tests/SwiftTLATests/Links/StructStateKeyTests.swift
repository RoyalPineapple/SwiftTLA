@testable import SwiftTLA
import Testing

/// The composer tells states apart by the author's struct itself: every stored field, whatever the author's `==` says,
/// and the export it writes is read from the struct.
struct StructStateKeyTests {
    typealias Model = HalfComparedLamps

    @Test func structuralIdentityIncludesFieldsIgnoredByAuthoredEquality() throws {
        let before = Model()
        var after = before
        try after.step(.flipPorch)
        #expect(before == after)
        #expect(Set([before.structuralIdentity, after.structuralIdentity]).count == 2)
    }

    @Test("a model whose == ignores a field still has every state")
    func everyStoredFieldTellsStatesApart() throws {
        let composition = try #require(LinkedComposition(composing: Model(), inputs: [.flipHall, .flipPorch]))
        let explored = try composition.explore()
        #expect(explored.states.count == 4)
        #expect(explored.edges.count == 8)
        // The author's `==` would merge states that differ only in `porch`.
        #expect(Model() == { var lamps = Model(); _ = lamps._apply(.flipPorch); return lamps }())
    }

    @Test("the export read from the struct is the machine's export of the same state")
    func exportReadsTheStruct() throws {
        var lamps = Model()
        for step in 0..<4 {
            let machine = Model.Subject._heldMachine(lamps)
            #expect(try SwiftTLA._heldFormal(Model.Subject.self, lamps) == machine.formalProjection(of: machine.snapshot))
            if step.isMultiple(of: 2) { _ = lamps._apply(.flipHall) } else { _ = lamps._apply(.flipPorch) }
        }
    }
}
