@testable import CheckFixtures
import SwiftTLATesting
import Testing

struct DirectedStorageNamingTests {
    @Test("Waiting slot, captured local and authored storage have distinct names")
    func preservesAuthoredAndCapturedValues() async throws {
        let report = try await #check(StorageCollisionStore.self)
        #expect(report.claims["authoredStoragePreserved"] == .held)
        #expect(report.claims["atomicResume"] == .held)
        #expect(report.claims["received"] == .reached)
        let witness = try #require(report.witnesses["received"])
        #expect(witness.steps.count == 5)
    }
}
