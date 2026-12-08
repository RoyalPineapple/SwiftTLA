import Testing
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct ProjectedFairnessTests {
    @Test("generated checking requires progress in the declared record field")
    func projectedProgress() throws {
        let machine = try ProjectedProgress.Machine.makeMachine()
        let graph = try MachineValidationGraph(initialMachines: [machine], maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(try graph.temporalResults(checking: [.Complete])[.Complete]?.status == .satisfied)
        let tla = try compiledFixture(ProjectedProgress.self, in: "ProjectedFairnessFixtures.swift").render().tlaBundle.tla
        #expect(tla.contains("WF_((position).progress)(Next)"))
        #expect(tla.contains("SF_((position).progress)(Next)"))
        let preserved = "Next /\\ UNCHANGED ((position).noise)"
        let compilation = try syntaxSpecification(ProjectedProgress.self, in: "ProjectedFairnessFixtures.swift")
        func checkSpec(_ module: String) throws {
            try StraightLineRenderedActionCheck.verifyFiniteInvocations(compilation.semantics.behavior,
                layout: compilation.layout, binders: compilation.bindings.binders, module: module)
        }
        try checkSpec(tla)
        try #require(tla.components(separatedBy: preserved).count == 2)
        for wrong in ["Next", "Next /\\ UNCHANGED ((position).progress)"] {
            #expect(throws: CompilationDiagnostic.self) {
                try checkSpec(tla.replacingOccurrences(of: preserved, with: wrong))
            }
        }
        let strong = "SF_((position).progress)(Next)"
        try #require(tla.components(separatedBy: strong).count == 2)
        for wrong in ["WF_((position).progress)(Next)", "SF_((position).noise)(Next)"] {
            #expect(throws: CompilationDiagnostic.self) {
                try checkSpec(tla.replacingOccurrences(of: strong, with: wrong))
            }
        }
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
        let graph = try MachineValidationGraph(initialMachines: [machine], maximumStates: 10)
        #expect(graph.transitions.count == 2)
        let result = try #require(graph.temporalResults(checking: [.Changed])[.Changed])
        #expect(result.status == .violated)
        let witness = try #require(result.witness)
        #expect(witness.cycle == [machine.snapshot, machine.snapshot])
        #expect(witness.cycleActions == [nil])
        let tla = try compiledFixture(ProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift").render().tlaBundle.tla
        let layout = try syntaxSpecification(ProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift").layout
        let fairness = try #require(StraightLineRenderedActionCheck.emittedSpecFairness(
            in: tla.components(separatedBy: "\n"), frameFields: layout.variables.map(\.formalName)))
        #expect(fairness == ["WF_(progress)(toggle)", "SF_(progress)(toggle)"])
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
        let tla = try compiled.render().tlaBundle.tla
        let clauses = try #require(StraightLineRenderedActionCheck.emittedSpecFairness(
            in: tla.components(separatedBy: "\n"), frameFields: compiled.layout.variables.map(\.formalName)))
        try #require(clauses.count == 1)
        #expect(clauses[0].hasPrefix("WF_") && clauses[0].contains("\nIN ") && clauses[0].hasSuffix("(Next)"))
        let selected = "  /\\ " + clauses[0]
        try #require(tla.components(separatedBy: selected).count == 2)
        let changed = tla.replacingOccurrences(of: selected, with: selected + "\n  \\/ TRUE")
        #expect(StraightLineRenderedActionCheck.emittedSpecFairness(
            in: changed.components(separatedBy: "\n"), frameFields: compiled.layout.variables.map(\.formalName)) == nil)

        for projection: StateExpr in [.variable("missing"), .nextState(.variable("progress"))] {
            var spec = try syntaxSource(ProjectedStuttering.self, in: "ProjectedFairnessFixtures.swift")
            spec.fairness = [.projected(.weakFairnessNext, projection)]
            #expect(throws: CompilationDiagnostic.self) { _ = try spec.compile() }
        }
    }

    @Test("refinement fairness uses abstract projections and all abstract successors")
    func projectedRefinement() throws {
        let stalled = try MachineValidationGraph(initialMachines: [ProjectedStuttering.Machine.makeMachine()], maximumStates: 10)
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
        let progressing = try MachineValidationGraph(initialMachines: [ProjectedProgress.Machine.makeMachine()], maximumStates: 10)
        let accepted = try progressing.refinementFailure(initialMachines: [ProjectedStuttering.Machine.makeMachine()]) { snapshot in
            var abstract = try ProjectedStuttering.Machine.makeMachine()
            if snapshot.state.position.noise == 1 { try abstract.send(.toggle) }
            return abstract
        }
        #expect(accepted == nil)
    }
}
