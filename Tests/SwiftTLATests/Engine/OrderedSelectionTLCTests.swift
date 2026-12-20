import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct OrderedSelectionTLCTests {
    @Test("TLC agrees with first satisfying member selection", .enabled(if: pinnedTLCIsInstalled))
    func checksFirstMatch() throws {
        let scenario = SwiftTLAEngineModels.OrderedSelection.Machine.ValidationScenario.run("choice", configuration: .init(matches: [false, true, true]),
            checking: Set(SwiftTLAEngineModels.OrderedSelection.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "OrderedSelection", id: "ordered-selection")
    }
}
