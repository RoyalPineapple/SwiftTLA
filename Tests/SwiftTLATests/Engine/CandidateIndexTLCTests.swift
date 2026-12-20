import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct CandidateIndexTLCTests {
    @Test("TLC agrees with the distinct-candidate index across a table rebuild", .enabled(if: pinnedTLCIsInstalled))
    func checksIndex() throws {
        let scenario = SwiftTLAEngineModels.CandidateIndex.Machine.ValidationScenario.run("index", configuration: .init(
            hashes: [-1, -1, 2, 1, -1, 2], identities: [0, 1, 2, 3, 0, 2], linearLimit: 2),
            checking: Set(SwiftTLAEngineModels.CandidateIndex.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "CandidateIndex", id: "candidate-index")
    }
}
