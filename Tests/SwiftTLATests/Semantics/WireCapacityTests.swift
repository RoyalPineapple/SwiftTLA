@_spi(Checking) import SwiftTLA
import Testing

/// A linked member's capacity bounds its messages in flight, each way: a step that would overfill the queue is no step, and the
/// check counts it.
struct WireCapacityTests {
    private func check<Machine: StateMachine>(
        _ machine: Machine, property: Machine.Property, push: Machine.Action, capacity: Int
    ) throws {
        let report = try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 100)
        // The door to the sender and the sender's outputs each hold `capacity`.
        try #require(report.coverage.context.wireQueueCapacity == capacity)
        let blocked = try #require(report.coverage.context.traversal?.queueCapacityRejections)
        if capacity < 3 {
            try #require(blocked > 0)
            try #require(report.coverage.stopReason == .exhausted)
            try #require(report.coverage.propertyResults[property]?.observed == .satisfied)
            print("Semantic probe · wire-capacity-\(capacity) · exhausted · holds")
        } else {
            guard case .counterexample(let violation) = report.outcome else {
                Issue.record("Expected three outputs waiting before the first is taken")
                return
            }
            // Each push waits at the sender's door and is taken there; its output then waits for the model.
            try #require(violation.transitions.map(\.action).filter { $0 == push }.count == 3)
            try #require(violation.transitions.count == 6)
            try #require(report.coverage.propertyResults[property]?.observed == .violated)
            print("Semantic probe · wire-capacity-\(capacity) · three pushes · violated")
        }
    }

    @Test("The first violation needs three outputs in flight before any is taken")
    func firstViolationAtCapacityThree() throws {
        try check(WireCapacityOne.Interleaving.makeMachine(), property: .noThreeWaiting, push: .push, capacity: 1)
        try check(WireCapacityTwo.Interleaving.makeMachine(), property: .noThreeWaiting, push: .push, capacity: 2)
        try check(WireCapacityThree.Interleaving.makeMachine(), property: .noThreeWaiting, push: .push, capacity: 3)
    }
}
