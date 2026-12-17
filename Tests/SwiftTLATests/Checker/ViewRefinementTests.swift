import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros
import Testing
import UpstreamParity

struct ViewRefinementTests {
    private typealias Machine = RefinementViewWalk.Machine
    private typealias Run = Machine.ValidationScenario

    @Test("a redirected edge cannot establish refinement of the omitted concrete step")
    func redirectedEdgeLeavesRefinementUndetermined() throws {
        let complete = try scenario(view: nil)
        let fullReport = try complete.checkReport(maximumStates: 4)
        guard case .exhausted(let fullGraph) = fullReport.outcome,
              case .transition(let source, let action, let target)? = fullGraph.refinementFailures[.History] else {
            Issue.record("Expected a concrete refinement failure at the second step")
            return
        }
        let initial = try #require(try complete.initialMachines().first)
        var replay = initial
        try replay.send(.advance)
        #expect(replay.snapshot == source)
        #expect(replay.state.history == 1)
        try replay.send(action)
        #expect(action == .advance)
        #expect(replay.snapshot == target)
        #expect(replay.state.history == 2)
        #expect(replay.state.phase == initial.state.phase)
        try #require(fullReport.propertyResults[.History]?.observed == .violated)
        #expect(fullReport.selectionSummary == .failed)

        let projected = try scenario(view: .phaseOnly).checkReport(maximumStates: 4, stateComparison: .exact)
        guard case .exhausted(let projectedGraph) = projected.outcome else {
            Issue.record("Expected the two-representative search to exhaust")
            return
        }
        let closing = try #require(projectedGraph.transitions[source]?.first)
        #expect(closing.action == action)
        #expect(closing.target == initial.snapshot)
        #expect(closing.target != target)
        #expect(projected.searchIdentity == .view)
        #expect(projectedGraph.refinementFailures[.History] == nil)
        #expect(projected.propertyResults[.History]?.expected == .satisfied)
        #expect(projected.propertyResults[.History]?.observed == nil)
        try #require(projected.coverage.propertyResults[.History]?.refinementUnavailableReason == .viewOmittedSnapshots)
        try #require(projected.selectionSummary == .undetermined)
        guard case .insufficient(let reasons) = projected.coverage.exactExplorationEvidence(requiring: [.History]) else {
            Issue.record("The omitted refinement step cannot substantiate exact completion")
            return
        }
        #expect(reasons.contains(.projectedSearch))
        #expect(reasons.contains(.propertiesUndetermined([.History])))
        print("Semantic probe · refinement-redirect · full=violated · reduced=unavailable")
    }

    @Test("merging distinct starting snapshots leaves refinement undetermined without any edges")
    func mergedStartsLeaveRefinementUndetermined() throws {
        let full = try scenario(view: nil, limit: 0, includeTerminalStart: true).checkReport(maximumStates: 4)
        guard case .exhausted(let fullGraph) = full.outcome,
              case .initialState(let rejected)? = fullGraph.refinementFailures[.History] else {
            Issue.record("Expected the complete check to reject the second start")
            return
        }
        #expect(rejected.state.history == 2)
        #expect(full.propertyResults[.History]?.observed == .violated)

        let projected = try scenario(view: .phaseOnly, limit: 0, includeTerminalStart: true).checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = projected.outcome else {
            Issue.record("Expected the one-representative search to exhaust")
            return
        }
        #expect(Set(projected.startingSnapshots.map(\.state.history)) == [0, 2])
        #expect(graph.initialStates.map(\.state.history) == [0])
        #expect(graph.transitions.values.allSatisfy { $0.isEmpty })
        #expect(projected.propertyResults[.History]?.expected == .satisfied)
        #expect(projected.propertyResults[.History]?.observed == nil)
        #expect(projected.coverage.propertyResults[.History]?.refinementUnavailableReason == .viewOmittedSnapshots)
        #expect(projected.selectionSummary == .undetermined)
    }

    @Test("an injective VIEW can establish refinement and a retained concrete violation still decides it")
    func supportedRefinementVerdictsSurviveView() throws {
        let good = try scenario(view: .byHistory, limit: 1).checkReport(maximumStates: 4, stateComparison: .exact)
        #expect(good.searchIdentity == .view)
        #expect(good.propertyResults[.History]?.observed == .satisfied)
        #expect(good.selectionSummary == .metWithinScope)
        guard case .insufficient(let reasons) = good.coverage.exactExplorationEvidence(requiring: [.History]) else {
            Issue.record("The injective VIEW established only the reported refinement verdict")
            return
        }
        #expect(reasons.contains(.projectedSearch))

        let bad = try scenario(view: .phaseOnly, property: .ScaledHistory).checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = bad.outcome,
              case .transition(let source, let action, let target)? = graph.refinementFailures[.ScaledHistory] else {
            Issue.record("Expected the retained first step to fail the scaled refinement")
            return
        }
        #expect(action == .advance)
        #expect(source.state.history == 0)
        #expect(target.state.history == 1)
        var replay = try #require(try scenario(view: .phaseOnly, property: .ScaledHistory).initialMachines().first)
        #expect(replay.snapshot == source)
        try replay.send(action)
        #expect(replay.snapshot == target)
        let redirect = try #require(graph.transitions[target]?.first)
        #expect(redirect.target == source)
        #expect(try replay.successor(for: redirect.action, matching: source) == nil)
        try replay.send(redirect.action)
        #expect(replay.state.history == 2)
        #expect(replay.snapshot != source)
        #expect(bad.propertyResults[.ScaledHistory]?.observed == .violated)
        #expect(bad.selectionSummary == .failed)
    }

    @Test("The direct refinement query cannot confirm an omitted VIEW edge")
    func directQueryRejectsOmittedBehavior() throws {
        var graph = try scenario(view: .phaseOnly).explore(maximumStates: 4)
        let configuration = try FairRefinementTarget.Configuration(N: 1)
        let initial = try FairRefinementTarget.Machine.initialMachines(configuration: configuration)
        let abstractStart = try #require(initial.first)
        var abstractNext = abstractStart
        try abstractNext.send(.advance)
        try #require(throws: (any Error).self) {
            try graph.refinementFailure(initialMachines: initial, abstractBehavior: .initialAndNext) { snapshot in
                snapshot.state.history == 0 ? abstractStart : abstractNext
            }
        }
        print("Semantic probe · view-omission · refinement=unavailable")
    }

    @Test("the parity runner cannot turn an omitted refinement step into a pass")
    func parityRunnerRejectsUnavailableRefinement() throws {
        let source = try compiledFixture(RefinementViewWalk.self, in: "ViewRefinementTests.swift")
        let abstract = try compiledFixture(FairRefinementTarget.self, in: "GeneratedRefinementBehaviorFixtures.swift")
        let full = try scenario(view: nil)
        let checked = try NativeValidationRunner.check(scenario: full,
            rendered: source.render(validation: full, linking: [abstract]), maximumStates: 4)
        #expect(checked.report.properties["History"] == .violated)

        let projected = try scenario(view: .phaseOnly)
        let rendered = try source.render(validation: projected, linking: [abstract])
        #expect(throws: NativeValidationRunnerError.unavailable("History")) {
            try NativeValidationRunner.check(scenario: projected, rendered: rendered, maximumStates: 4)
        }
    }

    @Test("native parity evidence preserves unavailable, violated, and satisfied VIEW refinements")
    func parityEvidencePreservesRefinementVerdicts() throws {
        let source = try compiledFixture(RefinementViewWalk.self, in: "ViewRefinementTests.swift")
        let abstract = try compiledFixture(FairRefinementTarget.self, in: "GeneratedRefinementBehaviorFixtures.swift")
        func export(_ run: Run) throws -> NativeScenarioRun {
            try NativeScenarioRun(run, rendered: source.render(validation: run, linking: [abstract]), maximumStates: 4)
        }

        let omitted = [try scenario(view: .phaseOnly),
                       try scenario(view: .phaseOnly, limit: 0, includeTerminalStart: true)]
        for scenario in omitted {
            let run = try export(scenario)
            let graph = try #require(run.native.graph)
            #expect(graph.isComplete && graph.usesView)
            #expect(run.native.checks.properties["History"] == .unavailable)
            #expect(throws: ScenarioExpectationError.unexpectedOutcome(
                check: .property("History"), expected: .satisfied, actual: .unavailable)) {
                try run.validateExpectations()
            }
        }

        let retained = try export(scenario(view: .phaseOnly, property: .ScaledHistory))
        let retainedGraph = try #require(retained.native.graph)
        guard case .violated(let trace)? = retained.native.checks.properties["ScaledHistory"] else {
            Issue.record("Expected native parity evidence to retain the concrete refinement violation")
            return
        }
        try trace.validate(in: retainedGraph.graph)
        #expect(trace.steps.map(\.action) == [nil, "advance"])

        let injective = try export(scenario(view: .byHistory, limit: 1))
        #expect(injective.native.graph?.usesView == true)
        #expect(injective.native.checks.properties["History"] == .satisfied)
        try injective.validateExpectations()
    }

    private func scenario(view: Run.View?, limit: Int = 2, includeTerminalStart: Bool = false,
        property: Machine.Property = .History) throws -> Run {
        .run("refinement", configuration: try .init(limit: limit, includeTerminalStart: includeTerminalStart),
            checking: [property], deadlock: nil, behavior: .initialAndNext, view: view)
    }
}

@TLAModel(.fixture)
private enum RefinementViewWalk {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Int>([0, 1, 2])) let limit: Int
        let includeTerminalStart: Bool
    }

    @_FixtureState struct State {
        var phase: Int = 0
        var history: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                history: .oneOf(If(config.includeTerminalStart, then: SetExpr<Int>(0, 2), else: SetExpr<Int>(0))))
            Do(Action.advance, when: state.history < config.limit) {
                state.phase.set(1 - state.phase)
                state.history.set(state.history + 1)
            }
            let abstract = Instance(of: FairRefinementTarget.Machine.self) { Bind(\.N, to: 1) }
            let scaled = Instance(of: FairRefinementTarget.Machine.self) { Bind(\.N, to: 1) }
            Refinement("History", instance: abstract, behavior: .initialAndNext) {
                Map(\.value, from: state.history)
            }
            Refinement("ScaledHistory", instance: scaled, behavior: .initialAndNext) {
                Map(\.value, from: 2 * state.history)
            }
            StateView("phaseOnly", state.phase)
            StateView("byHistory", state.history)
        }
    }
}
