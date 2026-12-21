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

    @Test func theMinimumLiteralIsRepresentableButItsNegationStillOverflows() throws {
        func model(_ number: String) -> String {
            """
            @TLAModel struct Minimum {
                private(set) var value = \(number)
                @Action mutating func flip() { value = -value }
            }
            """
        }
        let named = try export(model("Int.min"))
        #expect(named.tla.contains(#"Init == value = <<"__SwiftTLA_UTF8_V1__INT64", -32768, 0, 0, 0>>"#))
        #expect(named.tla.contains("flip_defined == __SwiftIntCanSubtract("))
        for spelling in ["-9_223_372_036_854_775_808", "-9223372036854775808"] {
            let literal = try export(model(spelling))
            #expect(literal.tla == named.tla)
            #expect(literal.configuration == named.configuration)
        }
        for spelling in ["9223372036854775808", "-9223372036854775809", "-18446744073709551616"] {
            let result = Gate.check(source: model(spelling), file: "Integers.swift")
            #expect(result.models.isEmpty)
            #expect(result.diagnostics.contains { $0.message.contains("integer literal") })
        }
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

    @Test(arguments: [(0, 0), (0, 2147483648), (2147483648, 0)])
    func refinementSettingsAndStateUseTheSameIntegerRepresentation(starts: (Int, Int)) throws {
        let source = """
            @TLAModel(refinementTarget: true) struct Target {
                let increment: Int
                private(set) var value = \(starts.0)
                @Action mutating func add() { value += increment }
            }
            @TLAModel struct Source {
                private(set) var count = \(starts.1)
                @Action mutating func add() { count += 1 }
                @Refinement var mapped: Target { Target(increment: 1, value: count) }
            }
            """
        let result = Gate.check(source: source, file: "RefineSettings.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.last).exported()
        let imported = try #require(model.imports.values.first)
        let wide = starts.0 != 0 || starts.1 != 0
        #expect(model.tla.contains("int64-v1") == wide)
        #expect(imported.tla.contains("int64-v1") == wide)
        #expect(model.tla.contains("value <- count"))
        #expect(model.tla.contains("mapped == mapped_target!Spec"))
        if wide {
            #expect(model.tla.contains(#"increment <- <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>"#))
            #expect(imported.tla.contains("__SwiftIntAdd(value, increment)"))
        } else {
            #expect(model.tla.contains("increment <- 1"))
            #expect(imported.tla.contains("value' = value + increment"))
        }
    }

    @Test func wideDivisionUsesTheWordOperator() throws {
        let module = try export("""
            @TLAModel struct Dividing {
                private(set) var value = 2147483648
                @Action mutating func halve() { value = value / 2 }
            }
            """)
        #expect(module.tla.contains(#"halve == value' = __SwiftIntQuotientAndRemainder(value, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>)[1]"#))
        #expect(!module.tla.contains("SwiftDiv("))
    }

    @Test func unsupportedWideOperationsCannotUseTLCArithmeticOnTuples() throws {
        do {
            _ = try export("""
                @TLAModel struct Counting {
                    private(set) var value = 2147483648
                    @Action mutating func countOnes() { value = [1, 2].count(where: { item in item == 1 }) }
                }
                """)
            Issue.record("A TLC cardinality cannot be assigned directly to a signed word.")
        } catch let error as ExportDefect {
            #expect(error.description.contains("Cannot export count(where:) with 64-bit integers"))
        }
    }
}
