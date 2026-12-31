import Foundation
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

extension CheckedOutputTLCTests {
    @Test func filteredProductChecksEvenTheLastDiscardedPair() throws {
        let model = try GateTests.model("""
            @TLAModel struct Grid {
                struct Entry: Hashable { let x: Int; let y: Int }
                let limit: Int
                private(set) var chosen: Entry
                init(limit: Int) {
                    self.limit = limit
                    chosen = #anyOf(Set((0...1000).flatMap { x in
                        (0...999).map { y in Entry(x: y, y: x) }
                    }).filter { entry in
                        ((entry.x + 2 * entry.y)...limit).contains(0)
                    })
                }
            }
            """)
        // The product exceeds TLC's one-million element construction limit. Only
        // the origin passes the filter, but all 1,001,000 ranges must be valid.
        let configuration = try model.exportedForComparison().configuration
        let states = try graph(model, count: 1, comparison: true,
            configurationOverride: "CONSTANT limit = 2999\n" + configuration)
        #expect(states == ["chosen=[x|->0,y|->0]"])

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try runTLC(model, in: directory, constants: ["limit": 2998])
        #expect(run.status == 10 && run.stdout.contains("Assumption") && run.stdout.contains("is false"), "\(run.stdout)")
    }
}
