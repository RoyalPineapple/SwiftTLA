import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct CheckVerdictTLCTests {
    @Test("TLC agrees with the checker on claim priority and interaction verdicts", .enabled(if: pinnedTLCIsInstalled))
    func checksDecisions() throws {
        let verdict = CheckRequest<SwiftTLAEngineModels.CheckVerdict>("claimVerdicts", configuration: .init(maximumRequirements: 2,
            claims: [.undetermined, .violated], deadlock: .present, stateLimit: true),
            checking: Set(SwiftTLAEngineModels.CheckVerdict.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(verdict, declaration: "CheckVerdict", id: "check-verdict")
        let interactions = CheckRequest<SwiftTLAEngineModels.PublicActionVerdict>("interactionVerdicts",
            checking: Set(SwiftTLAEngineModels.PublicActionVerdict.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(interactions, declaration: "PublicActionVerdict", id: "public-action-verdict")
        let coverage = CheckRequest<SwiftTLAEngineModels.ExactExplorationVerdict>("coverage", configuration:
            .init(projected: true, fingerprints: false, exhaustiveStarts: false, configuredStarts: true, startsMatch: false,
                exhausted: true, excluded: false, traversalDependent: true, traversalAvailable: true, missingProperties: true,
                unknownProperties: false, needsDeadlock: true, deadlockSelected: true, deadlockDefinite: false),
            checking: Set(SwiftTLAEngineModels.ExactExplorationVerdict.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(coverage, declaration: "ExactExplorationVerdict", id: "exact-exploration-verdict")
    }
}
