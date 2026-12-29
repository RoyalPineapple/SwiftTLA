@testable import SwiftTLA
import Testing

struct GlobalFreezePolicyModelTests {
    @Test("A move records its first hits only when all previously frozen fields remain equal")
    func agreesWithDirectFirstHitRule() throws {
        for first in 0...2 {
            for second in 0...2 {
                for changes in 0..<4 {
                    for goals in 0..<4 {
                        let levels = [first, second]
                        let changed = [changes & 1 != 0, changes & 2 != 0]
                        let hits = [goals & 1 != 0, goals & 2 != 0]
                        let config = GlobalFreezePolicy.Configuration(firstHits: levels, successorLevel: 2,
                            changed: changed, containsGoal: hits)
                        var model = try GlobalFreezePolicy.makeMachine(configuration: config)
                        try model.step(.decide)
                        var expected = levels
                        let admissible = !(0..<2).contains { levels[$0] == 1 && changed[$0] }
                        if admissible {
                            for field in 0..<2 where levels[field] == 0 && hits[field] { expected[field] = 2 }
                        }
                        #expect(model.admitted == admissible)
                        #expect(model.result == expected)
                        #expect(try model.violatedInvariants(atLevel: 1).isEmpty)
                    }
                }
            }
        }
    }

    @Test("Rejected candidates never record hits, including when a later frozen field changes")
    func detectsARollbackViolation() throws {
        let config = GlobalFreezePolicy.Configuration(firstHits: [0, 1], successorLevel: 2,
            changed: [true, true], containsGoal: [true, false])
        var model = try GlobalFreezePolicy.makeMachine(configuration: config)
        try model.step(.decide)
        #expect(!model.admitted && model.result == [0, 1])
        let mutant = model.replacing(result: [2, 1])
        #expect(try mutant.violatedInvariants(checking: [.rejectedMoveRecordsNoHits], atLevel: 1) == [.rejectedMoveRecordsNoHits])
    }

    @Test("A freeze decision cannot create an unrelated field or hit level")
    func detectsInventedField() throws {
        let config = GlobalFreezePolicy.Configuration(firstHits: [0], successorLevel: 2,
            changed: [true], containsGoal: [true])
        var model = try GlobalFreezePolicy.makeMachine(configuration: config)
        try model.step(.decide)
        var corruptedResult = model.result
        corruptedResult.append(0)
        let mutant = model.replacing(result: corruptedResult)
        #expect(try mutant.violatedInvariants(checking: [.eachFieldRetainsOneHitLevel], atLevel: 1) == [.eachFieldRetainsOneHitLevel])
    }

}

extension GlobalFreezePolicyModelTests {
    @Test("The held freeze decision retains the helper's actual hits and refuses a repeated decision")
    func heldFreezeDecision() throws {
        let config = GlobalFreezePolicy.Configuration(firstHits: [0, 1], successorLevel: 2,
            changed: [true, false], containsGoal: [true, true])
        let machine = try GlobalFreezePolicy.makeMachine(configuration: config)
        var value = try machine._systemModel()
        let ran = GlobalFreezePolicy._heldApply(.decide, on: &value)
        #expect(ran)
        #expect(value.result == [2, 1])
        let repeated = GlobalFreezePolicy._heldApply(.decide, on: &value)
        #expect(!repeated)
        #expect(value.result == [2, 1])
    }
}

private extension GlobalFreezePolicy {
    func replacing(result resultValue: [Int]? = nil) -> Self {
        Self(firstHits: firstHits, successorLevel: successorLevel, changed: changed, containsGoal: containsGoal,
            admitted: admitted, result: resultValue ?? result, finished: finished)
    }
}
