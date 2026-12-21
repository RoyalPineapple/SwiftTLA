import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct RangeGateTests {
    private func export(_ text: String) throws -> ExportedModule {
        let result = Gate.check(source: text, file: "Window.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported()
    }

    @Test func emptyRangesKeepTheirBoundsAndFlatteningKeepsTheRequiredOrder() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/RangeOrder.swift")
        let result = try export(String(contentsOf: path, encoding: .utf8))
        #expect(result.tla.contains("[lowerBound |-> 1, upperBound |-> 1]"))
        #expect(result.tla.contains("[lowerBound |-> 2, upperBound |-> 2]"))
        #expect(result.tla.contains("RECURSIVE SwiftFlatten(_)"))
        #expect(result.tla.contains("UNION"))
        #expect(result.tla.contains("window.lowerBound <= window.upperBound"))
    }

    @Test func matchingWiresKeepTheirOriginalPositions() throws {
        let result = try export("""
            @TLAModel struct Wiring {
                private(set) var wires = [true, false, true]
                private var matches: [Int] {
                    (1..<wires.count + 1).map { wire in wire }.filter { wire in wires[wire - 1] }
                }
                @Action mutating func clear() { wires = [] }
                @Invariant var ordered: Bool { matches == [1, 3] || matches.isEmpty }
            }
            """)
        #expect(result.tla.contains("SelectSeq("))
        #expect(result.configuration.contains("INVARIANT ordered_defined"))
    }

    @Test func aClosedRangeProvidesItsBoundsAndItsMembers() throws {
        let result = try export("""
            @TLAModel struct Board {
                private(set) var size = 3
                private var columns: ClosedRange<Int> { 1...size }
                @Action mutating func shrink(@In(\\Self.columns) value: Int) { size = value }
                @Invariant var shape: Bool { columns.count == size && columns.lowerBound == 1 && columns.upperBound == size }
            }
            """)
        #expect(result.tla.contains("columns.lowerBound..columns.upperBound"))
        #expect(result.tla.contains("columns_defined == 1 <= size"))
    }

    @Test func aSetHasNoFixedOrderForAnArray() {
        let result = Gate.check(source: """
            @TLAModel struct Bag {
                private(set) var keys: Set<Int> = [2, 1]
                private var duplicates: [Int] { keys.flatMap { [$0, $0] } }
                @Action mutating func clear() { keys = [] }
            }
            """, file: "Bag.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("no fixed order") })
    }
}
