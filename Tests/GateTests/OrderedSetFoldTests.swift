import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OrderedSetFoldTests {
    @Test func theMappingRunsBeforeTheRecursiveCall() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("SwiftTLATests/Semantics/StandardFoldLibraryFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let exported = try model.exportedForComparison()
        let lines = exported.tla.split(whereSeparator: \.isNewline)
        let helper = "FoldOperators_mapThenFoldSet_3"
        let report = try #require(lines.first { $0.hasPrefix(helper + "_iter_failure") })
        #expect(report.contains("IF " + helper + "_mapping_defined"))
        #expect(report.contains(helper + "_mapping_failure"))
        #expect(report.contains(helper + "_iter_defined"))
        #expect(report.contains(helper + "_combine_failure"))
        #expect(report.contains("Cardinality("))
        #expect(exported.tla.contains("__SwiftIntGreaterEqual("))
        #expect(exported.tla.contains("\\in elements : __SwiftIntInRange("))
        #expect(!exported.tla.contains("9223372036854775807"))
    }

    @Test func inferredClosureResultCanDifferFromTheElementType() throws {
        let model = try GateTests.model("""
            @TLAModel struct Convert {
                private(set) var value = 2
                private static func apply<T, U>(_ input: T, _ transform: (T) -> U) -> U { transform(input) }
                @Action mutating func run() {
                    let isPositive = Self.apply(value, { $0 > 0 })
                    if isPositive { value = 0 }
                }
            }
            """)
        #expect(try model.exported().tla.contains("apply_transform(argument0) == argument0 > 0"))
    }

    @Test func aCapturedLocalDoesNotTurnIntoAField() {
        let result = Gate.check(source: """
            @TLAModel struct Shadow {
                private(set) var value = 2
                private static func apply<T>(_ input: T, _ transform: (T) -> T) -> T { transform(input) }
                @Action mutating func run() {
                    let value = 8
                    self.value = Self.apply(value, { item in item + value })
                }
            }
            """, file: "Shadow.swift")
        #expect(!result.diagnostics.isEmpty)
    }
}
