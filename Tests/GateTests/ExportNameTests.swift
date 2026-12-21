import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ExportNameTests {
    @Test func anImplicitFieldMovesAsideForAnExplicitAction() throws {
        let result = Gate.check(source: """
            @TLAModel struct Numbering {
                private(set) var number = 0
                private(set) var number2 = 2
                @TLAName("number") @Action mutating func numberNode() { number = number2 }
                @Invariant var valid: Bool { number <= number2 }
            }
            """, file: "Numbering.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("number3' = number2"))
        #expect(module.tla.contains("valid == number3 <= number2"))
        let table = try #require(JSONSerialization.jsonObject(with: Data(module.names.utf8)) as? [String: Any])
        #expect(table["variables"] as? [String: String] == ["number3": "number", "number2": "number2"])
        #expect(table["actions"] as? [String: String] == ["number": "numberNode"])
    }

    @Test func twoExplicitNamesCannotDisplaceEachOther() throws {
        let result = Gate.check(source: """
            @TLAModel struct Duplicate {
                @TLAName("number") private(set) var position = 0
                @TLAName("number") @Action mutating func numberNode() { position = 1 }
            }
            """, file: "Duplicate.swift")
        let model = try #require(result.models.first)
        #expect(throws: ExportDefect.self) { try model.exported() }
    }
}
