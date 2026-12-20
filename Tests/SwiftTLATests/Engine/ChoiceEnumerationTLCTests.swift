import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct ChoiceEnumerationTLCTests {
    @Test("TLC agrees with script ordering and invalidating cached suffixes", .enabled(if: pinnedTLCIsInstalled))
    func checksCachedOrders() throws {
        let scenario = SwiftTLAEngineModels.ChoiceEnumeration.Machine.ValidationScenario.run("choices", configuration: .init(
            offered: [2, 2, 0, 0, 0], first: [2, 4, 0, 0, 0]),
            checking: Set(SwiftTLAEngineModels.ChoiceEnumeration.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "ChoiceEnumeration", id: "choice-enumeration-cache")
    }
}
