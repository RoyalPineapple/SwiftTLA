@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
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

    @Test("The fourth push waits at the sender even after there is room for another output")
    func refusedRequestAtBothSmallerCapacities() throws {
        try refusedPush(_CheckedSubject<WireCapacityOne>(configuredWith: .init()), capacity: 1,
            claim: .NoUnacceptedMessage, push: .push, accept: .deliver_self__send_sender, deliver: .deliver_sender_outputs) { model in
            #expect(model.$sender.member.pushes == 3)
            #expect(model.receiver.deliveries == 2)
        }

        try refusedPush(_CheckedSubject<WireCapacityTwo>(configuredWith: .init()), capacity: 2,
            claim: .NoUnacceptedMessage, push: .push, accept: .deliver_self__send_sender, deliver: .deliver_sender_outputs) { model in
            #expect(model.$sender.member.pushes == 3)
            #expect(model.receiver.deliveries == 1)
        }
    }

    private func refusedPush<Spec: SystemSpecification>(
        _ start: SystemSnapshot<Spec>, capacity: Int, claim: Spec.Property,
        push: Spec.Action, accept: Spec.Action, deliver: Spec.Action, verify: (Spec.Model) -> Void
    ) throws {
        // With identical queue lengths, waiting for outbox room alone admits the request.
        var full = start
        for _ in 0..<capacity {
            try full.step(push)
            try full.step(accept)
        }
        try full.step(push)
        #expect(full.snapshot.queues.map(\.pending.count) == [capacity, 1])
        #expect(try !full.isEnabled(accept))
        #expect(try full.violatedInvariants(checking: [claim], atLevel: 0).isEmpty)

        let report = try start.checkReport(properties: [claim], checkDeadlock: false, maximumStates: 100)
        guard case .counterexample(let violation) = report.outcome else {
            Issue.record("Expected an unaccepted fourth push:\n\(report)")
            return
        }
        #expect(violation.violations == [.invariant(claim)])
        let actions = violation.transitions.compactMap(\.action)
        #expect(actions.filter { $0 == push }.count == 4)
        #expect(actions.filter { $0 == accept }.count == 3)
        #expect(actions.filter { $0 == deliver }.count == 3 - capacity)
        #expect(actions.count == 10 - capacity)
        var replay = start
        for transition in violation.transitions {
            #expect(replay.snapshot == transition.before)
            try replay.step(try #require(transition.action))
            #expect(replay.snapshot == transition.after)
        }
        #expect(replay.snapshot.queues.map(\.pending.count) == [capacity, 1])
        #expect(try !replay.isEnabled(accept))
        verify(try replay._systemModel())
        // Free one output slot. The sender's three-push guard still refuses the front.
        try replay.step(deliver)
        #expect(replay.snapshot.queues.map(\.pending.count) == [capacity - 1, 1])
        #expect(try !replay.isEnabled(accept))
        #expect(try replay.violatedInvariants(checking: [claim], atLevel: 0) == [claim])
    }

    @Test("The selected invariant sees the third queued output until the receiver takes it")
    func readsWaitingOutputs() throws {
        var machine = try _CheckedSubject<WireCapacityThree>(configuredWith: .init())
        for number in 1...3 {
            try machine.step(.push)
            try machine.step(.deliver_self__send_sender)
            try #require(machine.snapshot.queues.map(\.pending.count) == [number, 0])
            let failed = try machine.violatedInvariants(checking: [.noThreeWaiting], atLevel: 2 * number)
            #expect(failed == (number == 3 ? [.noThreeWaiting] : []))
        }
        try machine.step(.deliver_sender_outputs)
        #expect(try machine.violatedInvariants(checking: [.noThreeWaiting], atLevel: 7).isEmpty)
    }

    @Test("The first violation needs three outputs in flight before any is taken")
    func firstViolationAtCapacityThree() throws {
        try check(_CheckedSubject<WireCapacityOne>(configuredWith: .init()), property: .noThreeWaiting, push: .push, capacity: 1)
        try check(_CheckedSubject<WireCapacityTwo>(configuredWith: .init()), property: .noThreeWaiting, push: .push, capacity: 2)
        try check(_CheckedSubject<WireCapacityThree>(configuredWith: .init()), property: .noThreeWaiting, push: .push, capacity: 3)
    }
}
