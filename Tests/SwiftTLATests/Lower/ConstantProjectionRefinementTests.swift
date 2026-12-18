import SwiftTLA
import SwiftTLACompiler
import SwiftTLAMacros
import Testing
import UpstreamParity

struct ConstantProjectionRefinementTests {
    private typealias Concrete = ConstantProjectionRefinement.Machine

    private var scenario: Concrete.ValidationScenario {
        .run("constantProjection", checking: [.Step], expectingViolations: [.Progress], deadlock: nil)
    }

    private func render(_ run: Concrete.ValidationScenario) throws -> RenderedSpecification {
        let concrete = try compiledFixture(ConstantProjectionRefinement.self, in: "ConstantProjectionRefinementTests.swift")
        let abstract = try compiledFixture(FairRefinementTarget.self, in: "GeneratedRefinementBehaviorFixtures.swift")
        return try concrete.render(validation: run, linking: [abstract])
    }

    @Test("A concrete step projected to a stutter simulates steps and violates fair abstract progress")
    func constantProjectionSeparatesStepAndProgress() throws {
        typealias Abstract = FairRefinementTarget.Machine
        let run = scenario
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

        let rendered = try render(run)
        // Each struct refinement owns the instance `RefinementTarget_<property>`.
        #expect(rendered.tlaBundle.root.tla.contains("Step == RefinementTarget_step!Init /\\ [][RefinementTarget_step!Next]_"))
        #expect(rendered.tlaBundle.root.tla.contains("Progress == RefinementTarget_progress!Spec"))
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

    @Test("pinned TLC checks the two generated refinement selections on the same concrete machine",
          .enabled(if: pinnedTLCIsInstalled))
    func pinnedTLCSeparatesStepAndProgress() throws {
        let run = scenario
        let rendered = try render(run)
        let stepsOnly = try rendered.tlaBundle(checking: ["Step"], checkDeadlock: false)
        let step = try pinnedTLCRun(bundle: stepsOnly, id: "constant-projection-step")
        try #require(step.outcome == .completed || step.outcome == .temporalTautology, "\(step.output)")

        let native = try NativeScenarioRun(run, rendered: rendered, maximumStates: 2)
        let graph = try #require(native.native.graph)
        var machine = try Concrete.makeMachine()
        let initial = try CanonicalState(machine.formalProjection(of: machine.snapshot)).key
        let invocation = try machine.formalCall(for: .advance)
        let label = try #require(rendered.actions.first { $0.sourceInvocationName == invocation.description }).renderedName
        try machine.send(.advance)
        let terminal = try CanonicalState(machine.formalProjection(of: machine.snapshot)).key
        try #require(graph.graph.initialStateKeys == [initial])
        try #require(graph.graph.edges == [.init(source: initial, action: label, target: terminal)])

        let progress = try rendered.tlaBundle(checking: ["Progress"], checkDeadlock: false)
        var observation: PropertyResult?
        let result = try pinnedTLCRun(bundle: progress, id: "constant-projection-progress") { outcome, retained in
            observation = try TLCPropertyCheck().propertyResult(check: .property("Progress"), outcome: outcome,
                graph: graph, renderedActions: rendered.actions, outputDirectory: retained,
                decodesConfiguredInt64: progress.usesConfiguredInt64)
        }
        try #require(result.outcome == .livenessViolation, "\(result.output)")
        guard case .violated(let trace)? = observation else {
            Issue.record("Expected the TLC liveness counterexample")
            return
        }
        #expect(trace.steps.map(\.state) == [initial, terminal, terminal])
        #expect(trace.steps.map(\.action) == [nil, label, nil])
        #expect(trace.cycleStartIndex == 1)
    }
}

/// One fair step from stage 0 to stage 1. Both refinements map every state to the abstract start, so the concrete step
/// is an abstract stutter: it satisfies the abstract initial predicate and next step, but not the abstract fairness.
@TLAModel
struct ConstantProjectionRefinement {
    private(set) var stage: Int = 0

    @Fair @Action mutating func advance() throws {
        try require(stage == 0)
        stage = 1
    }

    @TLAName("Step") @Refinement(behavior: .initialAndNext)
    var step: (configuration: FairRefinementTarget.Configuration, state: FairRefinementTarget.State) {
        get throws { (configuration: try .init(N: 1), state: .init(value: 0)) }
    }

    @TLAName("Progress") @Refinement
    var progress: (configuration: FairRefinementTarget.Configuration, state: FairRefinementTarget.State) {
        get throws { (configuration: try .init(N: 1), state: .init(value: 0)) }
    }
}
