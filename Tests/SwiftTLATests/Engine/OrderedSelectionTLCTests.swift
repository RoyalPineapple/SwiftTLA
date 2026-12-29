import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct OrderedSelectionTLCTests {
    @Test("TLC agrees with first satisfying member selection", .enabled(if: pinnedTLCIsInstalled))
    func checksFirstMatch() throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.OrderedSelection>("choice", configuration: .init(matches: [false, true, true]),
            checking: Set(SwiftTLAEngineModels.OrderedSelection.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "OrderedSelection", id: "ordered-selection")
    }
}
