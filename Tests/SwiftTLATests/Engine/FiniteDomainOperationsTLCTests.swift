import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct FiniteDomainOperationsTLCTests {
    @Test("TLC agrees with finite products and without-replacement support", .enabled(if: pinnedTLCIsInstalled))
    func checksEnumerationAndSampling() throws {
        let product = CheckRequest<SwiftTLAEngineModels.FiniteDomainOperations.Machine>("product", configuration: .init(
            dimensions: 2, radix: 2, bound: 10, requested: 0, sample: false),
            checking: Set(SwiftTLAEngineModels.FiniteDomainOperations.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(product, declaration: "FiniteDomainOperations", id: "finite-domain-product")
        let sample = CheckRequest<SwiftTLAEngineModels.FiniteDomainOperations.Machine>("sample", configuration: .init(
            dimensions: 2, radix: 2, bound: 10, requested: 2, sample: true),
            checking: Set(SwiftTLAEngineModels.FiniteDomainOperations.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(sample, declaration: "FiniteDomainOperations", id: "finite-domain-sample")
    }
}
