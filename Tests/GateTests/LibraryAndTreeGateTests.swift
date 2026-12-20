import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LibraryAndTreeGateTests {
    private func source(_ model: String) throws -> String {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/\(model).swift")
        return try String(contentsOf: path, encoding: .utf8)
    }

    @Test func aLibraryCanCallPrivateHelpersAndOtherLibrariesAcrossFiles() throws {
        let text = try source("SharedCounter")
        let start = try #require(text.range(of: "@TLAModel")).lowerBound
        let result = Gate.check(sources: [("Counter.swift", String(text[start...])), ("Counts.swift", String(text[..<start]))])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(Set(model.helpers.map(\.name.swift)) == ["Counts.next", "Counts.plusOne", "Limits.canCount"])
        let tla = try model.exported().tla
        #expect(tla.contains("Counts_next(value) == Counts_plusOne(value)"))
        #expect(tla.contains("Limits_canCount(value, limit) == Counts_next(value) <= limit"))
    }

    @Test func aLibraryMustBeAnEnumWithoutCases() {
        for text in ["@TLALibrary enum Counts { case invalid }", "@TLALibrary struct Counts {}"] {
            let result = Gate.check(source: text, file: "Counts.swift")
            #expect(result.diagnostics.contains { $0.message.contains("@TLALibrary") })
        }
    }

    @Test func unmarkedEnumsCannotSupplyLibraryHelpers() throws {
        let text = try source("SharedCounter").replacingOccurrences(of: "@TLALibrary enum Counts", with: "enum Counts")
        let result = Gate.check(source: text, file: "SharedCounter.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func anIndirectEnumChecksEachChildAndCallsItsHelperOnChildren() throws {
        let result = Gate.check(source: try source("KeyTree"), file: "KeyTree.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("RECURSIVE placing(_, _)"))
        #expect(tla.contains("RECURSIVE size(_)"))
        #expect(tla.contains("RECURSIVE IsRecursiveValue"))
        #expect(tla.contains(".node.value0"))
        #expect(tla.contains(".node.value2"))
    }

    @Test func aRecursiveCallMustUseASmallerTree() throws {
        let text = try source("KeyTree").replacingOccurrences(of: "size(left)", with: "size(branch)")
        let result = Gate.check(source: text, file: "KeyTree.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("`size` calls itself") })
    }
}
