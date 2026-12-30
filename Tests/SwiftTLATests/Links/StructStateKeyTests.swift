@testable import SwiftTLA
import Testing

/// The checker tells states apart by the author's struct itself: every stored field, whatever the author's `==` says,
/// and the export it writes is read from the struct.
struct StructStateKeyTests {
    typealias Model = HalfComparedLamps

    @Test func structuralIdentityIncludesFieldsIgnoredByAuthoredEquality() throws {
        let before = Model()
        var after = before
        after.flipPorch()
        #expect(before == after)
        #expect(Set([before.structuralIdentity, after.structuralIdentity]).count == 2)
    }

    @Test("a model whose == ignores a field still has every state")
    func everyStoredFieldTellsStatesApart() throws {
        let graph = try ReachabilityGraph(initialMachines: [_CheckedSubject<Model>(configuredWith: .init())], maximumStates: 4)
        let rows = graph.transitions
        #expect(rows.count == 4)
        #expect(rows.values.reduce(0) { $0 + $1.count } == 8)
        // The author's `==` would merge states that differ only in `porch`.
        #expect(Model() == { var lamps = Model(); lamps.flipPorch(); return lamps }())
    }

    @Test("the export read from the struct is the machine's export of the same state")
    func exportReadsTheStruct() throws {
        var lamp = Model.PorchLamp()
        for lit in [false, true] {
            #expect(lamp.lit == lit)
            #expect(try SwiftTLA._heldFormal(Model.PorchLamp.self, lamp) == lamp.formalProjection(of: lamp.snapshot))
            lamp.flip()
        }
    }
}
