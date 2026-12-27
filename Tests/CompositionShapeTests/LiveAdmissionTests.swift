@testable import SwiftTLA
import Testing

struct LiveAdmissionTests {
    @Test func ordinaryStepsNeverReadCheckerPredicates() throws {
        var machine = try LiveClaimTripwire.Machine.makeMachine()
        try machine.send(.write(value: 1))
        #expect(machine.state.slot == 2)
        try machine.step(.write(value: 0))
        #expect(machine.state.slot == 1)
    }

    @Test func ordinaryInputsStillObeyTheDeclaredDomain() {
        var model = GrowingInput()
        let first = model._apply(.take(value: 0))
        #expect(first)
        let second = model._apply(.take(value: 1))
        #expect(second)
        // The author's guard would admit 2 here. The declared input domain excludes it.
        let outside = model._apply(.take(value: 2))
        #expect(!outside)
        #expect(model.next == 2)
    }

    @Test func aRealAnswerMustFitTheSearchThatAskedForIt() throws {
        var engine = try CheckerRun(configuration: .init(
            budget: 10, goals: 0, invariants: 0, usesView: false, frozenFields: 2, shorterStops: false,
            stopOnViolation: false, stopOnReachability: false, retainGraph: true, temporalClaims: 0))
        #expect(throws: ComposedRefusal.self) { _ = try engine.send(.identity(seen: 0, moved: false)) }
        _ = try engine.send(.start)
        let short = FieldSet(members: [false])
        let complete = FieldSet(members: [false, false])
        #expect(throws: ComposedRefusal.self) {
            _ = try engine.send(.arrive(changed: short, containsGoal: complete, permitted: true))
        }
        let outputs = try engine.send(.arrive(changed: complete, containsGoal: complete, permitted: true))
        #expect(!outputs.isEmpty)
    }
}
