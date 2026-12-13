import SwiftTLA
import SwiftTLAMacros
import Testing
import UpstreamParity

struct ConstantProjectionRefinementTests {
    @Test("A concrete step projected to a stutter simulates steps and violates fair abstract progress")
    func constantProjectionSeparatesStepAndProgress() throws {
        typealias Concrete = ConstantProjectionRefinement.Machine
        typealias Abstract = FairRefinementTarget.Machine
        let run = Concrete.ValidationScenario.run("constantProjection", checking: [.Step],
            expectingViolations: [.Progress], deadlock: nil)
        let report = try run.checkReport(maximumStates: 2)
        let coverage = report.coverage
        try #require(coverage.stopReason == .exhausted)
        #expect(coverage.selectionSummary == .metWithinScope)
        #expect(coverage.propertyResults[.Step]?.observed == .satisfied)
        #expect(coverage.propertyResults[.Step]?.expected == .satisfied)
        #expect(coverage.propertyResults[.Progress]?.observed == .violated)
        #expect(coverage.propertyResults[.Progress]?.expected == .violated)

        guard case .exhausted(let graph) = report.outcome,
              case .fairness(let name, let witness)? = graph.refinementFailures[.Progress] else {
            Issue.record("Expected the full abstract specification to reject the concrete behavior")
            return
        }
        #expect(graph.refinementFailures[.Step] == nil)
        #expect(graph.transitions.count == 2)
        var concrete = try Concrete.makeMachine()
        let before = concrete.snapshot
        try concrete.send(.advance)
        let after = concrete.snapshot
        #expect(before.state.stage == 0 && after.state.stage == 1)
        #expect(try !concrete.isEnabled(.advance))
        let retained = try #require(graph.transitions[before]?.first)
        #expect(graph.transitions[before]?.count == 1)
        #expect(retained.action == .advance && retained.target == after)
        #expect(graph.transitions[after]?.isEmpty == true)
        #expect(witness.prefix == [before, after])
        #expect(witness.prefixActions == [.advance])
        #expect(witness.cycle == [after, after])
        #expect(witness.cycleActions == [nil])

        var abstract = try Abstract.makeMachine(configuration: .init(N: 1))
        let abstractStart = abstract.snapshot
        #expect(abstractStart.state.value == 0)
        let scope = try #require(try abstract.fairnessConditions().first)
        #expect(scope.name == name && !scope.isStrong && scope.matches(.advance))
        #expect(try abstract.isEnabled(.advance))
        try abstract.send(.advance)
        #expect(abstract.state.value == 1 && abstract.snapshot != abstractStart)

        let concreteSource = try compiledFixture(ConstantProjectionRefinement.self, in: "ConstantProjectionRefinementTests.swift")
        let abstractSource = try compiledFixture(FairRefinementTarget.self, in: "GeneratedRefinementBehaviorFixtures.swift")
        let rendered = try concreteSource.render(validation: run, linking: [abstractSource])
        #expect(rendered.tlaBundle.root.tla.contains("Step == abstract!Init /\\ [][abstract!Next]_"))
        #expect(rendered.tlaBundle.root.tla.contains("Progress == abstract!Spec"))
        #expect(rendered.checkNames == ["Step", "Progress"])
        let parity = try NativeScenarioRun(run, rendered: rendered, maximumStates: 2)
        #expect(parity.native.checks.properties["Step"] == .satisfied)
        guard case .violated(let trace)? = parity.native.checks.properties["Progress"] else {
            Issue.record("Expected the exported native result to retain the progress violation")
            return
        }
        let exportedGraph = try #require(parity.native.graph)
        try trace.validate(in: exportedGraph.graph)
        try parity.validateExpectations()
    }
}

@TLAModel
enum ConstantProjectionRefinement {
    struct State { var stage: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let advance = Do(Action.advance, when: state.stage == 0) { state.stage.set(1) }
            advance
            WeakFairness(advance)

            let abstract = Instance(of: FairRefinementTarget.Machine.self) { Bind(\.N, to: 1) }
            abstract
            Refinement("Step", instance: abstract, behavior: .initialAndNext) {
                Map(\.value, projecting: Expr<Int>(0))
            }
            Refinement("Progress", instance: abstract, behavior: .specification) {
                Map(\.value, projecting: Expr<Int>(0))
            }
        }
    }
}
