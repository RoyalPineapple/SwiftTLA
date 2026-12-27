@_spi(Checking) import SwiftTLA
import SwiftTLAMacros
import Testing

struct ExactExplorationEvidenceTests {
    private typealias Machine = ExactExplorationCounter.Machine
    private typealias Scenario = CheckRequest<Machine>

    @Test("Exact exploration requires complete snapshots, every legal start, exhaustion, and the requested checks")
    func strictScope() throws {
        let scenario = Scenario("all starts", checking: [.Bounded], deadlock: nil)
        let exact = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(exact.stateComparison == .exact)
        #expect(exact.context.enumeratesAllInitialStates)
        #expect(Set(exact.startingSnapshots.map(\.state.value)) == [0, 1])
        #expect(exact.coverage.context.traversal?.distinctStates == 3)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]).isEmpty)
        guard case .complete(let completion) = exact.coverage.exactExplorationEvidence(requiring: [.Bounded]) else {
            Issue.record("Expected exact completion from all legal starts")
            return
        }
        #expect(completion.requiredProperties == [.Bounded])
        #expect(!completion.checksDeadlock)
        #expect(completion.coverage.propertyResults[.Bounded]?.observed == .satisfied)
        #expect(completion.coverage.propertyResults[.Bounded]?.expected == .satisfied)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.BelowTwo], checkDeadlock: true)
            == [.propertiesNotSelected([.BelowTwo]), .deadlockNotSelected])
        #expect(try scenario.explore(maximumStates: 3, stateComparison: .exact).stateComparison == .exact)

        let fingerprint = try scenario.checkReport(maximumStates: 3)
        #expect(fingerprint.stateComparison == .fingerprint64)
        #expect(fingerprint.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.fingerprintComparison])
        #expect(fingerprint.propertyResults[.Bounded]?.observed == .satisfied)

        let view = try Scenario("by parity", checking: [.Bounded], deadlock: nil, view: "parity")
            .checkReport(maximumStates: 3, stateComparison: .fingerprint64)
        #expect(view.stateComparison == .fingerprint64)
        #expect(view.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.projectedSearch, .fingerprintComparison])
        // Snapshots that a VIEW merges on purpose are not fingerprint collisions.
        #expect(view.coverage.context.traversal?.viewOmittedSnapshots == true)
        #expect(view.coverage.context.traversal?.fingerprintOmittedSnapshots == false)
        let exactView = try Scenario("by parity", checking: [.Bounded], deadlock: nil, view: "parity")
            .checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(exactView.stateComparison == .exact)
        #expect(exactView.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.projectedSearch])

        let start = try Machine.makeMachine(.init(value: 0))
        let single = try start.checkReport(properties: [.Bounded], checkDeadlock: false, maximumStates: 3,
                                           stateComparison: .exact)
        #expect(single.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.startsNotExhaustive(.currentSnapshot)])

        let limited = try scenario.checkReport(maximumStates: 1, stateComparison: .exact)
        #expect(limited.stateComparison == .exact)
        #expect(limited.coverage.exactExplorationUnmetReasons(requiring: [.Bounded])
            == [.searchStopped(.stateLimit), .propertiesUndetermined([.Bounded])])

        for scoped in [fingerprint, view, single, limited] {
            guard case .insufficient(let reasons) = scoped.coverage.exactExplorationEvidence(requiring: [.Bounded]) else {
                Issue.record("Issued exact completion with insufficient traversal evidence")
                continue
            }
            #expect(reasons == scoped.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]))
        }
    }

    @Test("One retained search projects the same temporal witness twice across other searches")
    func independentProjections() throws {
        let checks = ModelChecks<Machine.Property>(properties: [.ReturnsBelowTwo], checkDeadlock: false)
        let starts = try Machine.initialMachines()
        let first = try #require(starts.first)
        let retained = try CheckerRun.validate(initialMachines: starts, maximumStates: 3, checking: checks,
            stopOnViolation: false, stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
        let rows = try #require(retained.graph)
        func project() throws -> ReachabilityGraph<Machine> {
            try rows.project(machine: first, starts: starts, checking: checks, behavior: .initialAndNext,
                             fairness: [], summary: retained.summary)
        }
        let before = try project()
        let finding = try #require(before.temporalResults[.ReturnsBelowTwo])
        let witness = try #require(finding.witness)
        #expect(finding.status == .violated)
        #expect(witness.prefix.map(\.state.value) == [1, 2])
        #expect(witness.cycle.map(\.state.value) == [2, 2])
        #expect(witness.prefixActions == [.advance])
        #expect(witness.cycleActions == [nil])

        let scenario = Scenario("bounded temporal", checking: [.ReturnsBelowTwo], deadlock: nil)
        let partial = try scenario.checkReport(maximumStates: 2, stateComparison: .exact)
        #expect(partial.coverage.stopReason == .stateLimit)
        #expect(partial.propertyResults[.ReturnsBelowTwo]?.observed == nil)
        let single = try Machine.makeMachine(.init(value: 0))
        let independent = try ReachabilityGraph(initialMachines: [single], maximumStates: 3, checking: checks)
        #expect(independent.initialStates == [single.snapshot])
        #expect(independent.temporalResults[.ReturnsBelowTwo]?.witness?.prefix.map(\.state.value) == [0, 1, 2])

        let again = try project()
        #expect(again.initialStates == Set(starts.map(\.snapshot)))
        #expect(again.temporalResults[.ReturnsBelowTwo]?.witness == witness)
        #expect(again.temporalResults[.ReturnsBelowTwo]?.status == .violated)
        #expect(again.stateCount == 3)
        #expect(again.edgeCount == 2)
        let path = try again.trace(to: witness.cycle[0])
        #expect(path.map(\.state) == witness.prefix)
        #expect(path.dropFirst().map(\.action) == witness.prefixActions)
    }

    @Test("A decisive expected violation is preserved even when strict exploration is incomplete")
    func expectedViolation() throws {
        let scenario = Scenario("expected counterexample", checking: [], expectingViolations: [.BelowTwo], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        let evidence = report.coverage
        #expect(evidence.propertyResults[.BelowTwo]?.expected == .violated)
        #expect(evidence.propertyResults[.BelowTwo]?.observed == .violated)
        #expect(evidence.selectionSummary == .metWithinScope)
        #expect(evidence.exactExplorationUnmetReasons(requiring: [.BelowTwo]) == [.searchStopped(.counterexample)])
        guard case .insufficient(let reasons) = evidence.exactExplorationEvidence(requiring: [.BelowTwo]) else {
            Issue.record("Issued exact completion for an early expected violation")
            return
        }
        #expect(reasons == [.searchStopped(.counterexample)])
    }

    @Test("Exhaustion cannot substitute a subset of configured roots")
    func actualRootsMustMatch() throws {
        let report = try DroppedRootScenario().checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(report.context.enumeratesAllInitialStates)
        #expect(report.startingSnapshots.count == 2)
        #expect(report.coverage.stopReason == .exhausted)
        #expect(report.coverage.context.traversal?.initialIdentities == 1)
        guard case .insufficient(let reasons) = report.coverage.exactExplorationEvidence(requiring: [.Bounded]) else {
            Issue.record("Issued exact completion after the search dropped a configured start")
            return
        }
        #expect(reasons == [.startsNotExhaustive(.configuredCandidates)])
    }

    private struct DroppedRootScenario: ModelValidationScenario {
        typealias Machine = ExactExplorationCounter.Machine
        typealias Property = Machine.Property

        let name = "droppedRoot"
        let displayName = "Dropped root"
        let compilationIdentity = ""
        let behavior = ModelBehavior.initialAndNext
        let checking = ModelChecks<Property>(properties: [.Bounded], checkDeadlock: false)
        let expectations: [Property: ValidationExpectation] = [.Bounded: .satisfied]
        let deadlockExpectation: ValidationExpectation? = nil
        let enumeratesAllInitialStates = true
        var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

        func initialMachines() throws -> [Machine] { try Machine.initialMachines() }

        func runValidation(initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int,
            checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
            fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
            fairnessFailure: (any Error)?, recording: (retainGraph: Bool, projectIdentity: Bool),
            observe: (MachineValidationObservation<Machine>) throws -> Void
        ) throws -> (summary: MachineValidationSummary<Property>, graph: CheckedGraph<Machine>?) {
            let subset = InitialEvaluationOutcomes(states: Array(initialOutcomes.states.prefix(1)), failures: initialOutcomes.failures)
            return try CheckerRun.validate(initialOutcomes: subset, maximumStates: maximumStates,
                checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                fairness: fairness, fairnessFailure: fairnessFailure, retaining: recording.retainGraph, observe: observe)
        }
    }
}

@TLAModel
struct ExactExplorationCounter {
    private(set) var value: Int = #anyOf(0...1)

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @TLAName("Bounded") @Invariant var bounded: Bool { value <= 2 }
    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { value < 2 }
    @TLAName("ReturnsBelowTwo") @Temporal var returnsBelowTwo: TemporalProperty { .alwaysEventually(value < 2) }
    @StateView var parity: Int { value % 2 }
}
