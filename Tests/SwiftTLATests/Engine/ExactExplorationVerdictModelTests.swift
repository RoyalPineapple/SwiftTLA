@testable import SwiftTLA
import Testing

struct ExactExplorationVerdictModelTests {
    @Test("the exactness verdict gives every applicable reason and no unrelated reason")
    func checksEvidenceLimits() throws {
        let complete = ExactExplorationVerdict.Configuration(projected: false, fingerprints: false, exhaustiveStarts: true,
            configuredStarts: true, startsMatch: true, exhausted: true, excluded: false, traversalDependent: false,
            traversalAvailable: true, missingProperties: false, unknownProperties: false, needsDeadlock: true,
            deadlockSelected: true, deadlockDefinite: true)
        let limited = ExactExplorationVerdict.Configuration(projected: true, fingerprints: true, exhaustiveStarts: false,
            configuredStarts: false, startsMatch: false, exhausted: false, excluded: true, traversalDependent: true,
            traversalAvailable: false, missingProperties: true, unknownProperties: true, needsDeadlock: true,
            deadlockSelected: false, deadlockDefinite: false)
        for (configuration, reasons) in [(complete, Set<ExactExplorationVerdict.Limit>()),
            (limited, Set(ExactExplorationVerdict.Limit.allCases).subtracting([.deadlockUndetermined]))] {
            for reason in ExactExplorationVerdict.Limit.allCases {
                var machine = try ExactExplorationVerdict.Machine.makeMachine(configuration: configuration)
                try machine.send(.assess(reason: reason))
                #expect(machine.state.applies == reasons.contains(reason))
                #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            }
        }
    }
}
