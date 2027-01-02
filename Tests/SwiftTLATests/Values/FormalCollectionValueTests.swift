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
}
