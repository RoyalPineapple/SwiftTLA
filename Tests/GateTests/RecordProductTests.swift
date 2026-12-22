import SwiftTLAExport
import Testing

struct RecordProductTests {
    private func module(inner: String, record: String = "Entry(x: x, y: y)") throws -> String {
        let model = try GateTests.model("""
            @TLAModel struct Grid {
                struct Entry: Hashable { let x: Int; let y: Int }
                let size: Int
                private(set) var chosen: Entry
                init(size: Int) {
                    self.size = size
                    chosen = #anyOf(Set((0..<size).flatMap { x in
                        (\(inner)).map { y in \(record) }
                    }))
                }
            }
            """)
        return try model.exported().tla
    }

    @Test func independentDimensionsKeepTheirOwnFieldsAndEvaluationOrder() throws {
        let product = try module(inner: "1...size", record: "Entry(x: y, y: x)")
        #expect(product.contains("IF 0..size - 1 = {} THEN {} ELSE [x: 1..size, y: 0..size - 1]"))
        #expect(!product.contains("UNION"))
        #expect(product.contains("\\A x \\in 0..size - 1 : 1 <= size"))
    }

    @Test func dependentOrRepeatedCoordinatesAreNotAProduct() throws {
        let dependent = try module(inner: "0...x")
        #expect(dependent.contains("UNION"))
        #expect(dependent.contains("y \\in 0..x"))
        let diagonal = try module(inner: "1...size", record: "Entry(x: x, y: x)")
        #expect(diagonal.contains("UNION"))
        #expect(diagonal.contains("[x |-> x, y |-> x]"))
    }

    @Test func anArrayDimensionIsAProductOfItsElements() throws {
        let listed = try module(inner: "[1, size]")
        #expect(listed.contains("{1, size}"))
        #expect(!listed.contains("<<1, size>>"))
    }
}
