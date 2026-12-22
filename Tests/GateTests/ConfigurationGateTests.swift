import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ConfigurationGateTests {
    private func checkJugs(_ capacity: String) throws -> Gate.Result {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/UpstreamParity/ValidationModels/ConfiguredDictionaryValues.swift")
        return try Gate.check(source: String(contentsOf: url, encoding: .utf8), file: url.path,
            values: ["jugs": capacity == "[:]" ? "[]" : #"["small", "big"]"#, "capacity": capacity])
    }

    private func configuredJugs(_ capacity: String) throws -> Model {
        let result = try checkJugs(capacity)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func aDictionaryUsesAModuleDefinitionWhileItsDomainStaysInTheConfiguration() throws {
        let module = try configuredJugs(#"["small": 3, "big": 5]"#).exported()
        #expect(module.configuration.contains("CONSTANT jugs = {\"small\", \"big\"}\n"))
        #expect(module.configuration.contains("CONSTANT capacity <- __SwiftTLASetting1\n"))
        #expect(module.tla.contains("__SwiftTLASetting1 == "))
        #expect(module.tla.contains("\"small\" :> 3"))
        #expect(module.tla.contains("@@"))
        #expect(module.tla.contains("\"big\" :> 5"))
        #expect(module.tla.split(separator: "\n").contains { $0.hasPrefix("EXTENDS ") && $0.contains("TLC") })
        let empty = try configuredJugs("[:]").exported()
        #expect(empty.tla.contains("__SwiftTLASetting1 == <<>>"))
    }

    @Test func arraySettingsKeepOrderRepetitionAndAuthoredNames() throws {
        let result = Gate.check(source: """
            @TLAModel struct Configured {
                let initial: [Int]
                private(set) var __SwiftTLASetting0 = 0
                @Action mutating func update() { __SwiftTLASetting0 = initial.count }
            }
            """, file: "Configured.swift", values: ["initial": "[3, 5, 3]"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.configuration.contains("CONSTANT initial <- __SwiftTLASetting0_\n"))
        #expect(module.tla.contains("__SwiftTLASetting0_ == <<3, 5, 3>>"))
    }

    @Test func duplicateKeysAndComputedValuesCannotBecomeLiteralSettings() throws {
        let duplicate = try checkJugs(#"["small": 3, "small": 5]"#)
        #expect(duplicate.models.isEmpty)
        #expect(duplicate.diagnostics.first?.message.contains("The value given for `capacity`") == true)
        let computed = try configuredJugs(#"["small": 2 + 1, "big": 5]"#)
        #expect(throws: ExportDefect.self) { try computed.exported() }
    }
}
