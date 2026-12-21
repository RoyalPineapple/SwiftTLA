import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct WideIntegerGateTests {
    private func export(_ source: String, values: [String: String] = [:]) throws -> ExportedModule {
        let result = Gate.check(source: source, file: "Integers.swift", values: values)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported()
    }

    private func fixture(_ name: String) throws -> ExportedModule {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/UpstreamParity/ValidationModels/\(name).swift")
        return try export(String(contentsOf: url, encoding: .utf8))
    }

    @Test func orderedAssignmentsCheckTheUpdatedValueBeforeTheSecondAddition() throws {
        let module = try fixture("OrderedOverflowModel")
        #expect(module.tla.contains("\\* SwiftTLA configured integers: int64-v1"))
        #expect(module.tla.contains("32767, 65535, 65535, 65534>>"))
        #expect(module.tla.contains("__SwiftIntCanAdd(__SwiftIntAdd(count,"))
        #expect(module.tla.contains("__SwiftIntInRange(count)"))
        #expect(module.configuration.contains("INVARIANT advance_defined\n"))
        #expect(!module.tla.contains("9223372036854775806"))
    }

    @Test func anOverflowDuringInitializationCannotFilterTheFailingState() throws {
        let module = try fixture("CheckedAdditionPrefixInitialModel")
        #expect(module.tla.contains("32767, 65535, 65535, 65535>>"))
        #expect(module.tla.contains("IF __SwiftIntCanAdd(second,"))
        #expect(module.tla.contains("Assert(FALSE, \"Invalid starting value for last\")"))
    }

    @Test func theLastNaturalTLCLiteralStaysOrdinaryAndTheNextUsesWords() throws {
        func model(_ number: String) throws -> ExportedModule {
            try export("""
                @TLAModel struct Boundary {
                    private(set) var value = \(number)
                    @Action mutating func update() { value = (value - 1) * 2 }
                }
                """)
        }
        let ordinary = try model("2147483647")
        #expect(ordinary.tla.contains("value = 2147483647"))
        #expect(!ordinary.tla.contains("int64-v1"))
        let wide = try model("2147483648")
        #expect(wide.tla.contains("__SwiftIntCanSubtract(value,"))
        #expect(wide.tla.contains("__SwiftIntCanMultiply(__SwiftIntSubtract(value,"))
        #expect(wide.configuration.contains("INVARIANT update_defined"))
    }

    @Test func aWideSettingIsBoundToAModuleDefinition() throws {
        let module = try export("""
            @TLAModel struct Configured {
                let limit: Int
                private(set) var value = 0
                @Action mutating func update() { value = limit }
            }
            """, values: ["limit": "2147483648"])
        #expect(module.configuration.contains("CONSTANT limit <- __SwiftIntSetting0\n"))
        #expect(module.tla.contains("__SwiftIntSetting0 == <<"))
        #expect(module.tla.contains("0, 0, 32768, 0>>"))
    }

    @Test func aRangeOfStartingValuesUsesTheSameWordsAsTheAction() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests")
            .appendingPathComponent("AdditionAssignmentModel.swift")
        let module = try export(String(contentsOf: url, encoding: .utf8))
        #expect(module.tla.contains("value \\in {__SwiftIntAdd("))
        #expect(module.tla.contains(" : offset \\in 0..1}"))
        #expect(module.tla.contains("offset \\div 65536, offset % 65536"))
        #expect(module.configuration.contains("INVARIANT advance_defined"))
    }

    @Test func aWideHalfOpenRangeOnlyEnumeratesItsOffsets() throws {
        let module = try export("""
            @TLAModel struct RangeStart {
                private(set) var value: Int = #anyOf(2147483648..<2147483651)
            }
            """)
        #expect(module.tla.contains("0, 0, 32768, 0>>"))
        #expect(module.tla.contains(" : offset \\in 0..2}"))
        #expect(!module.tla.contains("2147483648"))
    }

    @Test func aRangeTooLargeForTLCIsRefused() throws {
        #expect(throws: ExportDefect.self) {
            try export("""
                @TLAModel struct TooLarge {
                    private(set) var value: Int = #anyOf(0...2147483648)
                }
                """)
        }
    }

    @Test func unsupportedWideOperationsCannotUseTLCArithmeticOnTuples() throws {
        #expect(throws: ExportDefect.self) {
            try export("""
                @TLAModel struct Dividing {
                    private(set) var value = 2147483648
                    @Action mutating func halve() { value = value / 2 }
                }
                """)
        }
    }
}
