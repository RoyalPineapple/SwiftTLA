import CompilerFixtures
import Testing
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ProjectedFairnessTests {
    @Test("generated checking requires progress in the declared record field")
    func projectedProgress() throws {
        let machine = try ProjectedProgress.Machine.makeMachine()
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10,
            checking: .init(properties: [.Complete], checkDeadlock: false))
        #expect(graph.transitions.count == 4)
        #expect(graph.temporalResults[.Complete]?.status == .satisfied)
        let tla = try compiledFixture(ProjectedProgress.self, in: "ProjectedFairnessFixtures.swift").render().tlaBundle.tla
        #expect(tla.contains("WF_((position).progress)(Next)"))
        #expect(tla.contains("SF_((position).progress)(Next)"))
        let preserved = "Next /\\ UNCHANGED ((position).noise)"
        try #require(tla.components(separatedBy: preserved).count == 2)
        try #require(tla.components(separatedBy: "SF_((position).progress)(Next)").count == 2)
        let obligations = try machine.fairnessConditions()
        #expect(obligations.count == 3)
        for obligation in obligations {
            let qualifies = try #require(obligation.changes)
            #expect(try !qualifies(machine.snapshot, machine.snapshot))
        }
        for successor in try machine.successors() {
            for obligation in obligations {
                let changes = try #require(obligation.changes)
                #expect(try changes(machine.snapshot, successor.machine.snapshot) == (successor.action == .advance))
            }
        }
    }

    @Test("fairness on an unchanged variable permits a typed stuttering counterexample")
    func projectedStuttering() throws {
        let machine = try ProjectedStuttering.Machine.makeMachine()
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10,
            checking: .init(properties: [.Changed], checkDeadlock: false))
        #expect(graph.transitions.count == 2)
        let result = try #require(graph.temporalResults[.Changed])
        #expect(result.status == .violated)
        let witness = try #require(result.witness)
        #expect(witness.cycle == [machine.snapshot, machine.snapshot])
        #expect(witness.cycleActions == [nil])
        let tla = try compiledFixture(ProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift").render().tlaBundle.tla
        #expect(tla.contains("  /\\ WF_(progress)(toggle)\n"))

        let strongMachine = try StronglyProjectedStuttering.Machine.makeMachine()
        let strongGraph = try ReachabilityGraph(initialMachines: [strongMachine], maximumStates: 10,
            checking: .init(properties: [.Changed], checkDeadlock: false))
        #expect(strongGraph.transitions.count == 2)
        let strongResult = try #require(strongGraph.temporalResults[.Changed])
        #expect(strongResult.status == .violated)
        let strongWitness = try #require(strongResult.witness)
        #expect(strongWitness.cycle == [strongMachine.snapshot, strongMachine.snapshot])
        #expect(strongWitness.cycleActions == [nil])
        let strongTLA = try compiledFixture(StronglyProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift")
            .render().tlaBundle.tla
        #expect(strongTLA.contains("  /\\ SF_(progress)(toggle)\n"))
    }

    @Test("fairness arguments must name a resolved current-state projection")
    func parserArguments() throws {
        let parser = ParserSession()
        let scope = ParserSession.TypedFacadeScope.empty.extending(binding: "progress", to: .variable("progress"), shape: .int)
        let valid: ExprSyntax = "WeakFairnessNext(on: progress)"
        #expect(parser.decodeFairness(try #require(valid.as(FunctionCallExprSyntax.self)), scope: scope)
            == .projected(.weakFairnessNext, .variable("progress")))
        for source: ExprSyntax in ["WeakFairnessNext(progress)", "WeakFairnessNext(on: progress, on: progress)"] {
            #expect(parser.decodeFairness(try #require(source.as(FunctionCallExprSyntax.self)), scope: scope) == nil)
        }
        var local = try syntaxSource(ProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift")
        local.fairness = [.projected(.weakFairnessNext, .letIn([
            LocalOperator("Selected", body: .variable("progress"))
        ], .operatorApplication(.reference("Selected", arity: 0), [])))]
        let compiled = try local.compile()
        let tla = try compiled.productExport().tlaBundle.tla
        let clauses = tla.components(separatedBy: "\n  /\\ ").dropFirst().filter { $0.hasPrefix("WF_") }
        try #require(clauses.count == 1)
        // A local of a root expression is a top-level definition under its own name.
        #expect(tla.contains("\nSelected == progress\n"))
        #expect(clauses[0].hasPrefix("WF_(Selected)(Next)\n"))

        for projection: StateExpr in [.variable("missing"), .nextState(.variable("progress"))] {
            var spec = try syntaxSource(ProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift")
            spec.fairness = [.projected(.weakFairnessNext, projection)]
            #expect(throws: CompilationDiagnostic.self) { _ = try spec.compile() }
        }
    }

    @Test("refinement fairness uses abstract projections and all abstract successors")
    func projectedRefinement() throws {
        var stalled = try ReachabilityGraph(initialMachines: [ProjectedStuttering.Machine.makeMachine()], maximumStates: 10,
            checking: .init(properties: [], checkDeadlock: false))
        let failure = try stalled.refinementFailure(initialMachines: [ProjectedProgress.Machine.makeMachine()]) { snapshot in
            var abstract = try ProjectedProgress.Machine.makeMachine()
            if snapshot.state.noise == 1 { try abstract.send(.toggle) }
            return abstract
        }
        guard case .fairness(_, let witness) = try #require(failure) else {
            Issue.record("Expected an abstract projected-fairness violation")
            return
        }
        #expect(witness.cycle.allSatisfy { $0.state.progress == 0 })
        var progressing = try ReachabilityGraph(initialMachines: [ProjectedProgress.Machine.makeMachine()], maximumStates: 10,
            checking: .init(properties: [], checkDeadlock: false))
        let accepted = try progressing.refinementFailure(initialMachines: [ProjectedStuttering.Machine.makeMachine()]) { snapshot in
            var abstract = try ProjectedStuttering.Machine.makeMachine()
            if snapshot.state.position.noise == 1 { try abstract.send(.toggle) }
            return abstract
        }
        #expect(accepted == nil)
    }
}
