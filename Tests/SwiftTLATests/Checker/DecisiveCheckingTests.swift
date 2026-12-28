import Testing
import SwiftTLA

struct DecisiveCheckingTests {
    @Test("an infinite native graph yields a complete shortest invariant counterexample")
    func stopsAtInvariant() throws {
        let scenario = try #require(DecisiveCounter.scenarios().first { $0.name == "infinite" })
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
        let scenario = try #require(DecisiveCounter.scenarios().first { $0.name == "initialViolation" })
        guard case .counterexample(let result) = try scenario.check(maximumStates: 1) else {
            Issue.record("Expected an initial-state counterexample")
            return
        }
        #expect(result.violations == [.invariant(.belowThree)])
        #expect(result.trace.count == 1)
        #expect(result.trace.first?.action == nil)
        #expect(result.trace.first?.state.state.value == 3)
    }

    @Test("A reached initializer fault prevents checking even a previously prepared violating start")
    func initializationPrecedesViolation() throws {
        let scenario = try #require(DecisiveCounter.scenarios().first { $0.name == "initialViolation" })
        let machine = try #require(scenario.initialMachines().first)
        var attempts: [Int] = []
        var events = 0
        do {
            let starts = try [0, 1, 2].map { increment in
                attempts.append(increment)
                _ = try _checkedInitialValue(at: 1, projectingBefore: { try _nativeFormalProjection([]) }) {
                    try _nativeIntAdd(Int.max, increment)
                }
                return machine
            }
            _ = try CheckerRun.run(initialMachines: starts, maximumStates: 1,
                checking: .init(properties: [.belowThree], checkDeadlock: false), stopOnViolation: true) { _ in
                events += 1
            }
            Issue.record("The startup fault must prevent search")
        } catch let failure as InitialEvaluationFailure {
            #expect(failure.site == .initializer(1))
            #expect(failure.failure == .integerOverflow(.addition, operands: [Int.max, 1]))
        }
        #expect(attempts == [0, 1])
        #expect(events == 0)
    }

    @Test("A first initializer fault prevents a later deadlocking start from entering the search")
    func initialFailurePrecedesDeadlock() throws {
        let scenario = try #require(DecisiveCounter.scenarios().first { $0.name == "deadlock" })
        let machine = try #require(scenario.initialMachines().first)
        var attempts: [Int] = []
        var events = 0
        do {
            let starts = try [1, 0].map { increment in
                attempts.append(increment)
                _ = try _checkedInitialValue(at: 0, projectingBefore: { try _nativeFormalProjection([]) }) {
                    try _nativeIntAdd(Int.max, increment)
                }
                return machine
            }
            _ = try CheckerRun.run(initialMachines: starts, maximumStates: 3,
                checking: .init(properties: [], checkDeadlock: true), stopOnViolation: false) { _ in
                events += 1
            }
            Issue.record("A failed initializer cannot produce a deadlock")
        } catch let failure as InitialEvaluationFailure {
            #expect(failure.site == .initializer(0))
            #expect(failure.failure == .integerOverflow(.addition, operands: [Int.max, 1]))
            let prefix = try failure.formalBindingsBeforeFailure()
            #expect(prefix.entries.isEmpty)
        }
        #expect(attempts == [1])
        #expect(events == 0)
    }

    @Test("deadlock selection distinguishes a decisive failure from graph exhaustion")
    func preservesDeadlockSelection() throws {
        let scenarios = try DecisiveCounter.scenarios()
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
        let scenario = try #require(DecisiveCounter.scenarios().first { $0.name == "infinite" })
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
        let scenario = try #require(DecisiveConstraintCounter.scenarios().first)
        guard case .counterexample(let result) = try scenario.check(maximumStates: 2) else {
            Issue.record("A state constraint must not hide an invariant violation")
            return
        }
        #expect(result.violations == [.invariant(.belowTwo)])
        #expect(result.trace.map { $0.state.state.value } == [0, 1, 2])
    }
}
