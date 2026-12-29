@testable import ParityModels
import Testing
@testable import SwiftTLA
import UpstreamParity

struct NativeRefinementCheckingTests {
    private let directory = "Sources/UpstreamParity/ValidationModels"

    @Test("native refinement permits mapped stuttering independently of abstract exploration constraints")
    func acceptsNativeRefinement() throws {
        let graph = try ReachabilityGraph(initialMachines: NativeRefinementCounter.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.count == 5)
        #expect(graph.refinementFailures.isEmpty)
        let exported = try NativeModelRun(graph,
            rendered: checkedFixture(NativeRefinementCounter.Machine.self, in: "NativeRefinementFixtures.swift", directory: directory))
        #expect(exported.checks.properties["Refines"] == .satisfied)
        #expect(exported.rendered.refinementNames == ["Refines"])
        #expect(!exported.rendered.temporalNames.contains("Refines"))
        #expect(exported.rendered.tlaBundle.cfg.contains("PROPERTY Refines\n"))
        #expect(try exported.rendered.tlaBundle(checking: ["Refines"], checkDeadlock: false).cfg.contains("PROPERTY Refines\n"))
        guard case .violated(let trace) = exported.checks.deadlock else {
            Issue.record("Expected the terminal deadlock independently of the satisfied refinement")
            return
        }
        try trace.validate(in: exported.graph.graph)
    }

    @Test("incomplete native exploration cannot establish refinement")
    func incompleteNativeExplorationCannotEstablishRefinement() throws {
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: NativeRefinementCounter.Machine.initialMachines(), maximumStates: 1)
        }
    }

    @Test("native refinement failures retain the actual initial state or violating edge")
    func reportsNativeRefinementFailures() throws {
        for initial in try InvalidNativeRefinement.Machine.initialMachines() {
            let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4)
            let failure = try #require(graph.refinementFailures[.Refines])
            let exported = try NativeModelRun(graph,
                rendered: checkedFixture(InvalidNativeRefinement.Machine.self, in: "NativeRefinementFixtures.swift", directory: directory))
            guard case .violated(let trace) = exported.checks.properties["Refines"],
                  case .violated = exported.checks.properties["BelowTwo"],
                  case .violated = exported.checks.properties["ReachesFour"] else {
                Issue.record("All refinement, invariant, and temporal failures must be retained")
                continue
            }
            if initial.state.count == 0 {
                guard case .transition(let source, let action, let target) = failure else {
                    Issue.record("Expected the concrete edge that skips an abstract state")
                    continue
                }
                #expect(source.state.count == 0 && target.state.count == 2)
                #expect(action == .advance)
                #expect(trace.steps.map(\.action) == [nil, "advance"])
            } else {
                #expect(failure == .initialState(initial.snapshot))
                #expect(trace.steps.count == 1)
            }
        }
    }

    @Test("native refinement reports unfair mapped stuttering")
    func reportsAbstractFairnessViolation() throws {
        let graph = try ReachabilityGraph(initialMachines: FairNativeRefinement.Machine.initialMachines(), maximumStates: 3)
        guard case .fairness(_, let witness) = try #require(graph.refinementFailures[.Refines]) else {
            Issue.record("Expected an abstract fairness counterexample")
            return
        }
        #expect(witness.cycle.first == witness.cycle.last)
        #expect(witness.cycleActions == [nil])
        let exported = try NativeModelRun(graph,
            rendered: checkedFixture(FairNativeRefinement.Machine.self, in: "NativeRefinementFixtures.swift", directory: directory))
        guard case .violated(let trace) = exported.checks.properties["Refines"] else {
            Issue.record("Expected a retained refinement counterexample")
            return
        }
        #expect(trace.cycleStartIndex == witness.prefix.count - 1)
        #expect(trace.steps[try #require(trace.cycleStartIndex)].state == trace.steps.last?.state)
        #expect(trace.steps.last?.action == nil)
    }

    @Test("concrete fairness establishes abstract progress")
    func acceptsFairRefinement() throws {
        let initial = try FairConcreteRefinement.Machine.initialMachines()
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 3)
        #expect(graph.refinementFailures.isEmpty)
        var deferred = try ReachabilityGraph(initialMachines: initial, maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: false))
        let machine = try #require(initial.first)
        let failures = try machine.refinementFailures(in: &deferred, checking: [.Refines])
        #expect(failures.isEmpty)
        #expect(throws: NativeMachineEvaluationError.noMatchingCase) {
            _ = try ReachabilityGraph(initialMachines: initial, maximumStates: 3,
                checking: .init(properties: [], checkDeadlock: false), behavior: .specification,
                fairness: [(name: "Next", isStrong: false, matches: { _ in true },
                            changes: { _, _ in throw NativeMachineEvaluationError.noMatchingCase })])
        }
        // A missing declaration leaves the refinement undecided. No predicate ran and failed.
        enum Missing: Error { case declaration }
        let checks = ModelChecks<FairConcreteRefinement.Machine.Property>(properties: [], checkDeadlock: false)
        let run = try CheckerRun.validate(initialMachines: initial, maximumStates: 3, checking: checks,
            stopOnViolation: false, stopOnReachability: false, fairness: [], fairnessFailure: Missing.declaration,
            retaining: true) { _ in }
        let retained = try #require(run.graph)
        var failedQuery = try retained.project(machine: machine, starts: initial, checking: checks,
            behavior: .specification, fairness: [], summary: run.summary)
        let undecided = try machine.refinementFailures(in: &failedQuery, checking: [.Refines])
        #expect(undecided.isEmpty)
        guard case .unavailable(.fairnessUnavailable) = failedQuery.refinementVerdict(for: .Refines) else {
            Issue.record("Expected unavailable fairness, got \(failedQuery.refinementVerdict(for: .Refines))")
            return
        }
    }

    @Test("abstract enabledness includes successors missing from the concrete graph")
    func checksUnreachableAbstractSuccessors() throws {
        let graph = try ReachabilityGraph(initialMachines: StoppedConcreteRefinement.Machine.initialMachines(), maximumStates: 2)
        guard case .fairness(_, let witness) = try #require(graph.refinementFailures[.Refines]) else {
            Issue.record("Expected missing abstract progress")
            return
        }
        #expect(witness.cycle.allSatisfy { $0.state.count == 1 })
    }

    @Test("refinement maps action enabledness from the generated machine")
    func mapsActionEnabledness() throws {
        let initial = try #require(EnablednessNativeRefinement.Machine.initialMachines().first)
        #expect(try Set(initial.enabledActions()) == [.ready, .advance])
        let advanced = try #require(initial.successors().first { $0.action == .advance })
        #expect(try advanced.machine.enabledActions().isEmpty)
        let graph = try ReachabilityGraph(initialMachines: EnablednessNativeRefinement.Machine.initialMachines(), maximumStates: 3)
        #expect(graph.transitions.count == 2)
        #expect(graph.refinementFailures.isEmpty)
        let exported = try NativeModelRun(graph,
            rendered: checkedFixture(EnablednessNativeRefinement.Machine.self, in: "NativeRefinementFixtures.swift", directory: directory))
        #expect(exported.rendered.tlaBundle.tla.contains("INSTANCE EnablednessAbstract WITH enabled <- ENABLED advance"))
        #expect(exported.checks.properties["Refines"] == .satisfied)
    }

    @Test("native refinement rejects an abstract model with false assumptions")
    func rejectsAbstractAssumptions() throws {
        #expect(throws: ExplorationError.assumptionViolated) {
            try ReachabilityGraph(
                initialMachines: RejectedAbstractAssumptionRefinement.Machine.initialMachines(), maximumStates: 1)
        }
    }

    @Test("concrete failures take precedence over unfinished refinement")
    func preservesConcreteFailures() throws {
        let invalidInitial = try #require(InvalidNativeRefinement.Machine.initialMachines().first { $0.state.count == 0 })
        guard case .counterexample(let invariant) = try ReachabilityGraph.check(
            initialMachines: [invalidInitial], maximumStates: 2,
            checking: .init(properties: [.BelowTwo, .Refines], checkDeadlock: false)) else {
            Issue.record("Expected the concrete invariant counterexample")
            return
        }
        #expect(invariant.violations == [.invariant(.BelowTwo)])
        #expect(invariant.unevaluatedProperties.contains(.Refines))

        guard case .counterexample(let deadlock) = try ReachabilityGraph.check(
            initialMachines: NativeRefinementCounter.Machine.initialMachines(), maximumStates: 5,
            checking: .init(properties: [.Refines], checkDeadlock: true)) else {
            Issue.record("Expected the concrete deadlock counterexample")
            return
        }
        #expect(deadlock.violations == [.deadlock])
        #expect(deadlock.unevaluatedProperties == [.Refines])

        #expect(throws: ExplorationError.assumptionViolated) {
            try ReachabilityGraph<RejectedConcreteAssumptionRefinement.Machine>.check(
                initialMachines: RejectedConcreteAssumptionRefinement.Machine.initialMachines(), maximumStates: 1)
        }
        #expect(throws: ExplorationError.noInitialStates) {
            try ReachabilityGraph<NativeRefinementCounter.Machine>.check(initialMachines: [], maximumStates: 1)
        }
    }
}
