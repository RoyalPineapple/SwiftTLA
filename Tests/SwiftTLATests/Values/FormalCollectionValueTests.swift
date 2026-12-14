import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct FormalCollectionValueTests {
    @Test("Formal set membership preserves sequence order and repeated elements")
    func sequenceIdentity() {
        let sequences: FormalSet<[Int]> = [[1, 2], [2, 1], [1, 1, 2], [1, 2]]
        #expect(sequences.count == 3)
        #expect(sequences.contains([1, 1, 2]))
        #expect(!sequences.contains([1, 2, 1]))
    }

    @Test("formal collection values round-trip without host collection types")
    func roundTripsFormalValues() {
        let set = SetExpr<Int>(formalValue: .set([.int(1), .int(2)]))
        #expect(set?.elements.count == 2)
        #expect(set?.elements.contains(1) == true)
        #expect(set?.elements.contains(2) == true)

        let tuple = TupleExpr<Int>(formalValue: .tuple([.int(1), .int(2)]))
        #expect(tuple?.elements == [1, 2])
    }
}
