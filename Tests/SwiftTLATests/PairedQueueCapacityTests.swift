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
            try #require(violation.trace.compactMap(\.action) == [push, push, push])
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
}
