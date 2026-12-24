import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct BoolToggleGateTests {
    @Test("Toggling a Bool is negating it")
    func toggleNegates() throws {
        let result = Gate.check(source: """
            @TLAModel struct Spinner {
                private(set) var ticked = false
                @Action mutating func spin() { ticked.toggle() }
            }
            """, file: "Spinner.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("ticked' = (~ticked)"), "\(tla)")
    }
}
