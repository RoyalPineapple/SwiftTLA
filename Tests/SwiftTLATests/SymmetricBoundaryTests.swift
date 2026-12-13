import SwiftTLA
import Testing

struct SymmetricBoundaryTests {
    @Test("Actor exchange preserves checked and rejected arrivals and leaves VIEW refinement inconclusive")
    func preservesConstraintsAndRefinementAcrossActors() throws {
        typealias Model = SymmetricBoundary
        typealias Run = Model.Machine.ValidationScenario
        let config = Model.Configuration(includeFailure: false)
        let checking: Set<Run.Property> = [.Nonnegative, .Reached, .ProgressMapping]
        let full = try Run.run("complete", configuration: config, checking: checking, deadlock: nil).checkReport(maximumStates: 4)
        let reduced = try Run.run("stageOnly", configuration: config, checking: checking, deadlock: nil, view: .stageOnly)
            .checkReport(maximumStates: 4)
        #expect(full.coverage.stopReason == .exhausted && reduced.coverage.stopReason == .exhausted)
        #expect(full.coverage.propertyResults[.ProgressMapping]?.observed == .satisfied)
        #expect(reduced.coverage.propertyResults[.ProgressMapping]?.observed == nil)
        #expect(reduced.coverage.context.traversal?.viewOmittedSnapshots == true)
        #expect(full.coverage.goals[.Reached] == .reached(atConstraintBoundary: false))
        #expect(reduced.coverage.goals[.Reached] == .reached(atConstraintBoundary: false))
        #expect(full.coverage.context.traversal?.exclusions.actionCandidates == 2)
        #expect(full.coverage.context.traversal?.exclusions.successorStateCandidates == 2)
        #expect(reduced.coverage.context.traversal?.exclusions.actionCandidates == 1)
        #expect(reduced.coverage.context.traversal?.exclusions.successorStateCandidates == 1)
        guard case .exhausted(let graph) = full.outcome else {
            Issue.record("Expected complete coverage of the four executable snapshots")
            return
        }
        let starts = try Model.Machine.initialMachines(configuration: config)
        #expect(Set(starts.map(\.state.owner)) == [.a, .b])
        #expect(graph.initialStates == Set(starts.map(\.snapshot)))
        #expect(graph.transitions.count == 4)
        for start in starts {
            let mine = start.state.owner
            let other: Model.Member = mine == .a ? .b : .a
            let advance: Model.Action = .advance(member: mine)
            #expect(try start.isEnabled(advance))
            #expect(try !start.isEnabled(.advance(member: other)))

            var boundary = start
            try boundary.send(.outside(member: mine))
            #expect(boundary.state.owner == mine && boundary.state.stage == 2)
            #expect(try !boundary.satisfiesStateConstraint())
            #expect(graph.transitions[boundary.snapshot] == nil)

            var admitted = start
            try admitted.send(advance)
            let transition = try #require(graph.transitions[start.snapshot]?.first)
            #expect(graph.transitions[start.snapshot]?.count == 1)
            #expect(transition.action == advance && transition.target == admitted.snapshot)
            #expect(admitted.state.owner == mine && admitted.state.stage == 1)
            let fairness = try #require(try start.fairnessConditions().first)
            #expect(try fairness.matches(advance))
            #expect(try fairness.changes?(start.snapshot, admitted.snapshot) == true)

            var returned = admitted
            try returned.send(.reverse(member: mine))
            #expect(returned.snapshot == start.snapshot)
            var context = CheckingContext(registers: try start.initialCheckingRegisters())
            #expect(try !admitted.satisfiesActionConstraint(to: returned, checking: &context))
            #expect(graph.transitions[admitted.snapshot]?.isEmpty == true)
        }
    }

    @Test("Permuting actors also permutes a failing invocation without changing its failure or rollback")
    func preservesFailureUnderActorExchange() throws {
        let starts = try SymmetricBoundary.Machine.initialMachines(configuration: .init(includeFailure: true))
        #expect(Set(starts.map(\.state.owner)) == [.a, .b])
        for initial in starts {
            var machine = initial
            let member = machine.state.owner
            try machine.send(.advance(member: member))
            let before = machine.snapshot
            #expect(throws: NativeMachineEvaluationError.divisionByZero) {
                try machine.send(.fault(member: member))
            }
            #expect(machine.snapshot == before)
        }
    }
}
