import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct FiniteDomainOperationsTLCTests {
    @Test("TLC agrees with finite products and without-replacement support", .enabled(if: pinnedTLCIsInstalled))
    func checksEnumerationAndSampling() throws {
        let product = SwiftTLAEngineModels.FiniteDomainOperations.Machine.ValidationScenario.run("product", configuration: .init(
            dimensions: 2, radix: 2, bound: 10, requested: 0, sample: false),
            checking: Set(SwiftTLAEngineModels.FiniteDomainOperations.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(product, declaration: "FiniteDomainOperations", id: "finite-domain-product")
        let sample = SwiftTLAEngineModels.FiniteDomainOperations.Machine.ValidationScenario.run("sample", configuration: .init(
            dimensions: 2, radix: 2, bound: 10, requested: 2, sample: true),
            checking: Set(SwiftTLAEngineModels.FiniteDomainOperations.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(sample, declaration: "FiniteDomainOperations", id: "finite-domain-sample")
    }
}
