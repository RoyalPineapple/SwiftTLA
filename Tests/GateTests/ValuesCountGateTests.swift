import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Counting a dictionary's values counts keys: a value held under two keys counts twice, as Swift counts it. TLC's
/// verdict on the same source is in `CheckedOutputTLCTests.countedValuesCountEachKey`.
struct ValuesCountGateTests {
    static let source = """
        @TLAModel struct MarkedSeats {
            private(set) var marks: [Int: Bool] = [1: true, 2: true, 3: false]
            @Action mutating func clear(@In(1...3) _ seat: Int) throws {
                try #when(marks[seat] == true)
                marks[seat] = false
            }
            @Invariant var filtered: Bool { marks.values.filter { $0 }.count + marks.values.filter { !$0 }.count == 3 }
            @Invariant var counted: Bool { marks.values.count(where: { mark in mark }) == marks.values.filter { $0 }.count }
            @Reachable var twoMarked: Bool { marks.values.count(where: { $0 }) == 2 }
        }
        """

    static func seats() throws -> Model {
        let result = Gate.check(source: source, file: "MarkedSeats.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test("A count of a dictionary's values goes over its keys")
    func countsOverKeys() throws {
        let tla = try Self.seats().exported().tla
        #expect(tla.contains("Cardinality({key \\in DOMAIN marks : LET each == marks[key] IN each})"), "\(tla)")
    }

    @Test("Values still refuse what would order them")
    func orderingStaysRefused() {
        let source = Self.source.replacingOccurrences(of: "marks.values.filter { $0 }.count + ", with: "marks.values.sorted().count + ")
        #expect(!Gate.check(source: source, file: "MarkedSeats.swift").diagnostics.isEmpty)
    }
}
