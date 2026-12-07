import Testing
import SwiftTLA

struct DecisiveCheckingTests {
    @Test("an infinite native graph yields a complete shortest invariant counterexample")
    func stopsAtInvariant() throws {
        let scenario = try #require(DecisiveCounter.Machine.validationScenarios().first { $0.name == "infinite" })
        guard case .counterexample(let result) = try scenario.check(maximumStates: 3) else {
            Issue.record("Expected a decisive invariant result, not graph exhaustion")
            return
        }
        #expect(result.violations == [.invariant(.belowThree)])
        #expect(result.trace.map { $0.state.state.value } == [0, 2, 3])
        #expect(result.trace.map(\.action) == [nil, .jump, .advance])
        #expect(result.unevaluatedProperties == [.nonnegative])
        #expect(throws: ExplorationError.stateLimitExceeded(3)) {
            _ = try scenario.explore(maximumStates: 3)
        }
    }

    @Test("an initial violation requires no successor exploration")
    func stopsAtInitialState() throws {
        let scenario = try #require(DecisiveCounter.Machine.validationScenarios().first { $0.name == "initialViolation" })
        guard case .counterexample(let result) = try scenario.check(maximumStates: 1) else {
            Issue.record("Expected an initial-state counterexample")
            return
        }
        #expect(result.violations == [.invariant(.belowThree)])
        #expect(result.trace.count == 1)
        #expect(result.trace.first?.action == nil)
        #expect(result.trace.first?.state.state.value == 3)
    }

    @Test("a decisive property result retains a prior initialization failure")
    func decisiveResultRetainsInitialFailure() throws {
        let scenario = try #require(DecisiveCounter.Machine.validationScenarios().first { $0.name == "initialViolation" })
        let machine = try #require(scenario.initialMachines().first)
        let reason = NativeMachineEvaluationError.invalidRandomSubsetCount(-1)
        let result = try MachineValidator.run(
            initialOutcomes: .init(states: [machine], failures: [
                .init(site: .initializer(0), failure: reason,
                    projectingBefore: { throw TLAStateProjectionDiagnostic.invalidValue(path: "eager prefix projection") })
            ]), maximumStates: 1,
            checking: .init(properties: [.belowThree], checkDeadlock: false), stopOnViolation: true
        ) { _ in }
        #expect(result.completion == .decisiveViolation)
        #expect(result.violatedInvariants == [.belowThree])
        #expect(result.firstEvaluationFailure == reason)
    }

    @Test("an initial failure takes precedence over deadlock without discarding a valid initial state")
    func initialFailurePrecedesDeadlock() throws {
        let scenario = try #require(DecisiveCounter.Machine.validationScenarios().first { $0.name == "deadlock" })
        let machine = try #require(scenario.initialMachines().first)
        let reason = NativeMachineEvaluationError.integerOverflow(.addition,
            operands: [Int.max, 1])
        let result = try MachineValidator.run(
            initialOutcomes: .init(states: [machine], failures: [
                .init(site: .initializer(0), failure: reason,
                    projectingBefore: { try TLAStateProjection(validating: []) })
            ]), maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: true), stopOnViolation: false
        ) { _ in }
        #expect(result.initialStates == 1)
        #expect(result.deadlockFound)
        #expect(result.completion == .evaluationFailure(reason))
    }

    @Test("deadlock selection distinguishes a decisive failure from graph exhaustion")
    func preservesDeadlockSelection() throws {
        let scenarios = try DecisiveCounter.Machine.validationScenarios()
        let deadlock = try #require(scenarios.first { $0.name == "deadlock" })
        guard case .counterexample(let result) = try deadlock.check(maximumStates: 3) else {
            Issue.record("Expected a deadlock counterexample")
            return
        }
        #expect(result.violations == [.deadlock])
        #expect(result.trace.map { $0.state.state.value } == [0, 2])
        #expect(result.unevaluatedProperties == deadlock.checking.properties)
        let exhaustive = try #require(scenarios.first { $0.name == "exhaustive" })
        guard case .exhausted(let graph) = try exhaustive.check(maximumStates: 3) else {
            Issue.record("Disabled deadlock checking must permit exhaustion")
            return
        }
        #expect(graph.transitions.count == 3)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.nonnegative] != nil)
    }

    @Test("disabled invariants and resource cutoffs cannot produce counterexample success")
    func preservesIncompleteResults() throws {
        let scenario = try #require(DecisiveCounter.Machine.validationScenarios().first { $0.name == "infinite" })
        #expect(throws: ExplorationError.stateLimitExceeded(3)) {
            _ = try ReachabilityGraph.check(initialMachines: scenario.initialMachines(), maximumStates: 3,
                                            checking: .init(properties: [], checkDeadlock: false))
        }
        #expect(throws: ExplorationError.invalidStateLimit(0)) {
            _ = try scenario.check(maximumStates: 0)
        }
    }

    @Test("a constraint-excluded violation retains its complete incoming trace")
    func preservesBoundaryWitness() throws {
        let scenario = try #require(DecisiveConstraintCounter.Machine.validationScenarios().first)
        guard case .counterexample(let result) = try scenario.check(maximumStates: 2) else {
            Issue.record("A state constraint must not hide an invariant violation")
            return
        }
        #expect(result.violations == [.invariant(.belowTwo)])
        #expect(result.trace.map { $0.state.state.value } == [0, 1, 2])
    }
}
