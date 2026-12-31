import Foundation
import Testing
@testable import SwiftTLA
@testable import UpstreamParity

struct SimulationCheckingTests {
    @Test("Simulation never treats a depth cutoff as success")
    func checksEachBehaviorLevel() throws {
        let initial = try SimulationDepthCounterModel(configuredWith: .init())
        let checking = ModelChecks<SimulationDepthCounterModel.Property>(
            properties: [.BeforeThirdState], checkDeadlock: false)
        var generator = SystemRandomNumberGenerator()

        let bounded = try MachineSimulator.run(
            initialMachines: [initial], maximumDepth: 1, checking: checking, using: &generator)
        guard case .inconclusive(let prefix, let reason) = bounded else {
            Issue.record("A depth cutoff cannot establish satisfaction")
            return
        }
        #expect(reason == .maximumDepth)
        #expect(prefix.map { $0.state.value } == [0, 1])

        let violating = try MachineSimulator.run(
            initialMachines: [initial], maximumDepth: 2, checking: checking, using: &generator)
        guard case .counterexample(let witness) = violating else {
            Issue.record("The third state must violate the invariant")
            return
        }
        #expect(witness.violations == [.invariant(.BeforeThirdState)])
        #expect(witness.trace.map { $0.state.value } == [0, 1, 2])
        #expect(witness.transitions.map(\.action) == [.loop, .loop])
    }

    @Test("Simulation checks every successor of its chosen action before sampling")
    func checksUnchosenCandidate() throws {
        let initial = try CandidateSafetySimulationModel(configuredWith: .init())
        let candidates = try initial.successors(for: .choose)
        #expect(Set(candidates.map { $0.value }) == [0, 1])
        var generator = LastCandidateGenerator()

        let result = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 1,
            checking: .init(properties: [.NonZero], checkDeadlock: false), using: &generator)
        guard case .counterexample(let witness) = result else {
            Issue.record("The invalid candidate must fail before a safe successor is sampled")
            return
        }
        #expect(witness.violations == [.invariant(.NonZero)])
        #expect(witness.trace.map { $0.state.value } == [2, 0])

        let fairness: [MachineFairnessCondition<CandidateSafetySimulationModel,
            CandidateSafetySimulationModel.Action>] = [
                (name: "choose", isStrong: false, matches: { _ in true },
                 changes: { _, _ in throw NativeMachineEvaluationError.noMatchingCase })
            ]
        // A fault in the first occurrence is reached before the invariant decision.
        for stopping in [false, true] {
            #expect(throws: NativeMachineEvaluationError.noMatchingCase) {
                _ = try CheckerRun.run(initialMachines: [initial], maximumStates: 4,
                    checking: .init(properties: [.NonZero], checkDeadlock: false),
                    stopOnViolation: stopping, fairness: fairness) { _ in }
            }
        }
        // Only a continuing run can ask about the second occurrence.
        let later: [MachineFairnessCondition<CandidateSafetySimulationModel,
            CandidateSafetySimulationModel.Action>] = [
                (name: "choose", isStrong: false, matches: { _ in true }, changes: { _, target in
                    if target.value == 1 { throw NativeMachineEvaluationError.noMatchingCase }
                    return false
                })
            ]
        let partial = try CheckerRun.run(initialMachines: [initial], maximumStates: 4,
            checking: .init(properties: [.NonZero], checkDeadlock: false),
            stopOnViolation: true, fairness: later) { _ in }
        #expect(partial.completion == .decisiveViolation)
        #expect(partial.fairnessEnabledness == nil)
        #expect(throws: NativeMachineEvaluationError.noMatchingCase) {
            _ = try CheckerRun.run(initialMachines: [initial], maximumStates: 4,
                checking: .init(properties: [.NonZero], checkDeadlock: false),
                stopOnViolation: false, fairness: later) { _ in }
        }
    }

    @Test("Simulation checks initial invariants before excluding constrained states")
    func checksConstrainedInitialCandidate() throws {
        let initial = try ConstrainedInitialSafetySimulationModel.initialMachines()
        #expect(initial.map { $0.value } == [0, 1])
        var selectedIndex = FirstCandidateGenerator()
        #expect(Int.random(in: 0..<initial.count, using: &selectedIndex) == 0)
        var generator = FirstCandidateGenerator()

        let result = try MachineSimulator.run(initialMachines: initial, maximumDepth: 1,
            checking: .init(properties: [.OnlyZero], checkDeadlock: false), using: &generator)
        guard case .counterexample(let witness) = result else {
            Issue.record("A constrained-out initial state still has to satisfy invariants")
            return
        }
        #expect(witness.violations == [.invariant(.OnlyZero)])
        #expect(witness.trace.map { $0.state.value } == [1])

        // The same simulation limits can describe walks from every start or from one sampled start.
        typealias Machine = ConstrainedInitialSafetySimulationModel
        let mode = ValidationCheckingMode.simulation(traces: 3, maximumDepth: 1)
        let configured = CheckRequest<Machine>("configured", checking: [.OnlyZero], deadlock: nil, checkingMode: mode)
        let sampled = CheckRequest<Machine>("sampled", checking: [.OnlyZero], deadlock: nil, checkingMode: mode,
            samplesStarts: true) { sample in
            guard sample else { return initial }
            var first = FirstCandidateGenerator()
            return [initial[Int.random(in: initial.indices, using: &first)]]
        }
        let all = try configured.checkReport(maximumStates: 2)
        #expect(all.context.startingSelection == .configuredCandidates)
        #expect(all.context.enumeratesAllInitialStates)
        #expect(all.startingSnapshots.map { $0.value } == [0, 1])

        let report = try sampled.checkReport(maximumStates: 2)
        #expect(report.context.startingSelection == .sampledCandidates)
        #expect(!report.context.enumeratesAllInitialStates)
        #expect(report.startingSnapshots.map { $0.value } == [0])
    }

    @Test("Simulation checks later traces before reporting inconclusive")
    func checksRequestedTraceCount() throws {
        let initial = try LaterTraceSafetySimulationModel.initialMachines()
        let checking = ModelChecks<LaterTraceSafetySimulationModel.Property>(
            properties: [.NonNegative], checkDeadlock: false)
        var firstOnly = LaterTraceCandidateGenerator()
        let one = try MachineSimulator.run(initialMachines: initial, maximumDepth: 2,
            checking: checking, using: &firstOnly)
        guard case .inconclusive(_, .deadEnd) = one else {
            Issue.record("The first safe trace must end without proving the invariant")
            return
        }

        var both = LaterTraceCandidateGenerator()
        let two = try MachineSimulator.run(initialMachines: initial, maximumDepth: 2,
            traceCount: 2, checking: checking, using: &both)
        guard case .counterexample(let witness) = two else {
            Issue.record("A later sampled trace must expose its counterexample")
            return
        }
        #expect(witness.violations == [.invariant(.NonNegative)])
        #expect(witness.trace.map { $0.state.value } == [2, 1, -1])

        #expect(throws: ExplorationError.invalidSimulationTraceCount(0)) {
            var generator = LaterTraceCandidateGenerator()
            _ = try MachineSimulator.run(initialMachines: initial, maximumDepth: 2,
                traceCount: 0, checking: checking, using: &generator)
        }
    }

    @Test("model-owned simulation settings drive generated-machine sampling")
    func configuredScenarioSamplesRequestedTraces() throws {
        let scenario = try #require(LaterTraceSafetySimulationModel.scenarios().first)
        #expect(scenario.checkingMode == .simulation(traces: 2, maximumDepth: 2))
        var generator = LaterTraceCandidateGenerator()
        let result = try scenario.simulate(using: &generator)
        guard case .counterexample(let witness) = result else {
            Issue.record("The configured second trace must expose its counterexample")
            return
        }
        #expect(witness.violations == [.invariant(.NonNegative)])
        #expect(witness.trace.map { $0.state.value } == [2, 1, -1])
    }

    @Test("a sampled trace reports a temporal counterexample with a lasso")
    func sampledTemporalWitness() throws {
        let scenario = try #require(SampledTemporalViolationModel.scenarios().first)
        var generator = FirstCandidateGenerator()
        let result = try scenario.simulate(using: &generator)
        guard case .temporalCounterexample(let property, let witness, let trace) = result else {
            Issue.record("The sampled trace must expose a violating lasso")
            return
        }
        #expect(property == .EventuallyThree)
        #expect(trace.map { $0.state.value } == [0, 1, 2])
        #expect(!witness.cycle.isEmpty)
    }

    @Test("a sampled trace without a temporal violation is inconclusive")
    func sampledTemporalNonproof() throws {
        let scenario = try #require(SampledTemporalNonproofModel.scenarios().first)
        var generator = FirstCandidateGenerator()
        let result = try scenario.simulate(using: &generator)
        guard case .inconclusive(let trace, let reason) = result else {
            Issue.record("The sampled trace must not establish temporal satisfaction")
            return
        }
        #expect(trace.map { $0.state.value } == [0, 1])
        #expect(reason == .maximumDepth)
    }

    @Test("constraints and sampling cannot treat an omitted fair action as disabled")
    func fairnessUsesRawEnablednessAcrossConstraintsAndSampling() throws {
        let scenario = try #require(SampledFairTemporalModel.scenarios().first)
        let initial = try scenario.initialMachines()
        var raw = try #require(initial.first)
        #expect(try raw.isEnabled(.advance))
        try raw.send(.advance)
        #expect(raw.value == 1)
        #expect(try !raw.satisfiesStateConstraint())

        var generator = LastCandidateGenerator()
        let result = try MachineSimulator.run(initialMachines: initial,
            maximumDepth: 1, checking: scenario.checking, using: &generator)
        guard case .inconclusive(let trace, _) = result else {
            Issue.record("An unvisited fair action cannot be treated as disabled")
            return
        }
        #expect(trace.map { $0.state.value } == [0, 0])

        let retained = try ReachabilityGraph(initialMachines: initial, maximumStates: 4,
            checking: scenario.checking)
        #expect(Set(retained.transitions.keys.map { $0.value }) == [0])
        #expect(retained.temporalResults[.EventuallyOne]?.status == .vacuous)

        let exhaustive = CheckRequest<SampledFairTemporalModel>(scenario.name,
            label: scenario.displayName, checking: [.EventuallyOne], deadlock: scenario.deadlockExpectation,
            checkingMode: .exhaustive, behavior: scenario.behavior)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let report = try NativeValidationRunner.run(scenario: exhaustive,
            caseID: "constrained-fairness", rendered: checkedScenario(exhaustive, in: "SimulationCheckingFixtures.swift"), maximumStates: 4, to: output)
        #expect(report.graphComplete && report.states == 1)
        #expect(report.properties["EventuallyOne"] == .vacuous)
    }

    @Test("a sampled trace reports a fair counterexample when the fair action becomes disabled")
    func sampledFairTemporalWitness() throws {
        let scenario = try #require(SampledFairTemporalViolationModel.scenarios().first)
        var generator = FirstCandidateGenerator()
        let result = try scenario.simulate(using: &generator)
        guard case .temporalCounterexample(let property, let witness, let trace) = result else {
            Issue.record("The final stutter is fair because advance is disabled")
            return
        }
        #expect(property == .EventuallyTwo)
        #expect(trace.map { $0.state.value } == [0, 1])
        #expect(!witness.cycle.isEmpty && witness.cycle.allSatisfy { $0.value == 1 })
    }
}
