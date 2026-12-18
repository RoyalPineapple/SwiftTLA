import SwiftTLA
import Testing

/// A wire's capacity bounds the messages in flight on it: a push onto a full wire is no step, and the check counts it.
struct WireCapacityTests {
    private func check<Machine: StateMachine>(
        _ machine: Machine, property: Machine.Property, push: Machine.Action, capacity: Int
    ) throws {
        let report = try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 100)
        try #require(report.coverage.context.wireQueueCapacity == capacity)
        let blocked = try #require(report.coverage.context.traversal?.queueCapacityRejections)
        if capacity < 3 {
            try #require(blocked > 0)
            try #require(report.coverage.stopReason == .exhausted)
            try #require(report.coverage.propertyResults[property]?.observed == .satisfied)
            print("Semantic probe · wire-capacity-\(capacity) · exhausted · holds")
        } else {
            guard case .counterexample(let violation) = report.outcome else {
                Issue.record("Expected three pushes before the first delivery")
                return
            }
            try #require(blocked == 0)
            try #require(violation.transitions.map(\.action) == [push, push, push])
            try #require(report.coverage.propertyResults[property]?.observed == .violated)
            print("Semantic probe · wire-capacity-\(capacity) · three pushes · violated")
        }
    }

    @Test("The first violation needs three messages in flight before any delivery")
    func firstViolationAtCapacityThree() throws {
        try check(WireCapacityOne.Interleaving.makeMachine(), property: .noThreeWaiting, push: .push, capacity: 1)
        try check(WireCapacityTwo.Interleaving.makeMachine(), property: .noThreeWaiting, push: .push, capacity: 2)
        try check(WireCapacityThree.Interleaving.makeMachine(), property: .noThreeWaiting, push: .push, capacity: 3)
    }
}
