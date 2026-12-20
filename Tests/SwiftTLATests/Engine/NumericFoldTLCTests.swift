import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct NumericFoldTLCTests {
    @Test("TLC agrees with bounded sums after opposite-sign cancellation", .enabled(if: pinnedTLCIsInstalled))
    func checksCancellation() throws {
        let scenario = SwiftTLAEngineModels.NumericFold.Machine.ValidationScenario.run("sum", configuration: .init(
            operands: [-4, 3, 4], minimum: -5, maximum: 5),
            checking: Set(SwiftTLAEngineModels.NumericFold.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "NumericFold", id: "numeric-fold")
    }
}
