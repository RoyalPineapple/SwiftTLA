import SwiftTLA
import Testing

struct PairedQueueCapacityTests {
    private func check<Machine: StateMachine>(
        _ machine: Machine, property: Machine.Property, push: Machine.Action, capacity: Int
    ) throws {
        let report = try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 100)
        try #require(report.coverage.context.pairQueueCapacity == capacity)
        let blocked = try #require(report.coverage.context.traversal?.queueCapacityRejections)
        if capacity < 3 {
            try #require(blocked > 0)
            try #require(report.coverage.stopReason == .exhausted)
            try #require(report.coverage.propertyResults[property]?.observed == .satisfied)
            print("Semantic probe · pair-capacity-\(capacity) · exhausted · holds")
        } else {
            guard case .counterexample(let violation) = report.outcome else {
                Issue.record("Expected three pushes before the first delivery")
                return
            }
            try #require(blocked == 0)
            try #require(violation.transitions.map(\.action) == [push, push, push])
            try #require(report.coverage.propertyResults[property]?.observed == .violated)
            print("Semantic probe · pair-capacity-\(capacity) · three pushes · violated")
        }
    }

    @Test("The first violation needs three messages in flight before any delivery")
    func firstViolationAtCapacityThree() throws {
        try check(CapacityOne.Interleaving.makeMachine(), property: .NoThreeWaiting, push: .sender_push, capacity: 1)
        try check(CapacityTwo.Interleaving.makeMachine(), property: .NoThreeWaiting, push: .sender_push, capacity: 2)
        try check(CapacityThree.Interleaving.makeMachine(), property: .NoThreeWaiting, push: .sender_push, capacity: 3)
    }
    @Test("An exhausted search that a full queue cut short is not an exact completion")
    func fullQueuePreventsExactCompletion() throws {
        let bounded = try CapacityOne.Machine.ValidationScenario.run("one waiting", checking: [.NoThreeWaiting], deadlock: nil)
            .checkReport(maximumStates: 100, stateComparison: .exact)
        try #require(bounded.coverage.stopReason == .exhausted)
        // The property is false at capacity three. Here it only holds because later pushes were refused.
        try #require(bounded.propertyResults[.NoThreeWaiting]?.observed == .satisfied)
        let rejected = try #require(bounded.coverage.context.traversal?.queueCapacityRejections)
        try #require(rejected > 0)
        guard case .insufficient(let reasons) = bounded.coverage.exactExplorationEvidence(requiring: [.NoThreeWaiting]) else {
            Issue.record("Issued exact completion after a full queue refused \(rejected) steps")
            return
        }
        #expect(reasons == [.queueCapacityRejections(rejected)])
    }

    @Test("A queue that never fills past its capacity keeps an exact completion")
    func sufficientQueueKeepsExactCompletion() throws {
        let roomy = try CapacityThree.Machine.ValidationScenario.run("three waiting", checking: [], deadlock: nil)
            .checkReport(maximumStates: 100, stateComparison: .exact)
        #expect(roomy.coverage.context.traversal?.queueCapacityRejections == 0)
        #expect(roomy.coverage.exactExplorationUnmetReasons(requiring: []).isEmpty)
    }

    @Test("A check from the live pair uses the state comparison it names")
    func livePairNamesItsComparison() throws {
        let pair = try CapacityThree.Machine.makeMachine()
        let exact = try pair.checkReport(properties: [], checkDeadlock: false, maximumStates: 100, stateComparison: .exact)
        #expect(exact.stateComparison == .exact)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: []) == [.startsNotExhaustive(.currentSnapshot)])

        let hashed = try pair.checkReport(properties: [], checkDeadlock: false, maximumStates: 100, stateComparison: .fingerprint64)
        #expect(hashed.stateComparison == .fingerprint64)
        #expect(hashed.coverage.exactExplorationUnmetReasons(requiring: [])
            == [.fingerprintComparison, .startsNotExhaustive(.currentSnapshot)])
        // A check that names no comparison keeps the default.
        let unnamed = try pair.checkReport(properties: [], checkDeadlock: false, maximumStates: 100)
        #expect(unnamed.stateComparison == .fingerprint64)
    }
}
