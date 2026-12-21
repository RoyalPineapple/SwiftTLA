import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ChoiceGateTests {
    @Test func aLaterChoiceCanReadAnEarlierOne() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/Choice.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let choice = try #require(result.models.first)
        let bad = try #require(result.models.first { $0.name.swift == "BadChoice" })
        let tla = try choice.exported().tla
        #expect(tla.contains("\\E first \\in 0..2"))
        #expect(tla.contains("\\E second \\in 0.."))
        #expect(try bad.exported().tla.contains("divide_defined == \\A divisor \\in"))
    }

    @Test func aChoiceMustHaveACollection() throws {
        let source = """
            @TLAModel struct M {
                private(set) var value = 0
                @Action mutating func take() throws {
                    let pick = try #oneOf(42)
                    value = pick
                }
            }
            """
        let error = try #require(Gate.check(source: source, file: "M.swift").diagnostics.first)
        #expect(error.message == "Choose from a range, set or array of the value's type.")
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "42")
    }
}
