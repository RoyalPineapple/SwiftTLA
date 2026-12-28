import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TransitionTemporalTests {
    private enum PredicateError: Error { case evaluated }

    private func checker() -> TemporalGraphAdapter<Int, Int, Int> {
        .init(states: [0, 1, 2, 10, 11, 99], transitions: [
            0: [.init(source: 0, action: 0, target: 1)],
            1: [.init(source: 1, action: 1, target: 2)],
            10: [.init(source: 10, action: 0, target: 11)]
        ], fairness: [(1, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
    }

    @Test("Transition predicates retain a violating edge and its fair continuation")
    func retainsEdgeWitness() throws {
        let result = try checker().analyze(.always { before, after in
            before == after || before != 0
        }, initialStates: [0], renderScope: String.init)
        #expect(result.status == .violated)
        let witness = try #require(result.witness)
        #expect(witness.prefix == [0, 1, 2])
        #expect(witness.prefixActions == [0, 1])
        #expect(witness.cycle == [2, 2])
        #expect(witness.cycleActions == [nil])
    }

    @Test("A bad transition is a counterexample only if its destination has a fair continuation")
    func badEdgeRequiresFairContinuation() throws {
        let condition: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .always { before, after in before == after }
        let cases: [(enabledness: [Int: Bool], status: TemporalAnalysisStatus, reason: TemporalDiagnosticReason)] = [
            ([0: false, 1: false], .violated, .violatingFairLasso),
            ([0: false, 1: true], .satisfied, .satisfied),
            ([0: true, 1: true], .vacuous, .noFairBehavior)
        ]
        for example in cases {
            // Strong fairness rules out stuttering at each state where filtered progress was enabled.
            let checker = TemporalGraphAdapter<Int, Int, Int>(states: [0, 1],
                transitions: [0: [.init(source: 0, action: 0, target: 1)]],
                fairness: [(1, true)], matches: { $0 == $1 },
                actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 },
                enabledness: [1: example.enabledness])
            let result = try checker.analyze(condition, initialStates: [0], renderScope: String.init)
            #expect(result.enabledActions["1"] == example.enabledness)
            #expect(result.status == example.status)
            #expect(result.reason == example.reason)
            if example.status == .violated {
                let witness = try #require(result.witness)
                #expect(witness.prefix == [0, 1])
                #expect(witness.prefixActions == [0])
                #expect(witness.cycle == [1, 1])
                #expect(witness.cycleActions == [nil])
            } else {
                #expect(result.witness == nil)
            }
        }
    }

    @Test("Implicit stuttering remains subject to the declared transition predicate")
    func checksStuttering() throws {
        let result = try checker().analyze(.always { before, after in before != after },
            initialStates: [1], renderScope: String.init)
        #expect(result.status == .violated)
        let witness = try #require(result.witness)
        #expect(zip(witness.prefix, witness.prefix.dropFirst()).contains { $0 == $1 })
        #expect(witness.prefixActions.contains(nil))
        #expect(witness.prefix.contains(2))
    }

    @Test("Transition properties preserve each initial root and ignore unreachable states")
    func preservesReachability() throws {
        let result = try checker().analyze(.always { before, after in
            if before == 99 { throw PredicateError.evaluated }
            return before == after || before != 10
        }, initialStates: [0, 10], renderScope: String.init)
        #expect(result.status == .violated)
        #expect(result.witness?.prefix == [10, 11])
        #expect(result.witness?.prefixActions == [0])
        #expect(try checker().analyze(.always { before, after in before <= after },
            initialStates: [0, 10], renderScope: String.init).status == .satisfied)
    }

    @Test("An unavailable fairness scope preserves finite safety and withholds genuine temporal verdicts")
    func reportsSafetyWithoutFairnessResolution() throws {
        let eventually: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .eventually { value, _ in value == 2 }
        let result = try checker().analyze(eventually, initialStates: [0], checkSafetyPrefixes: true,
            fairnessAvailable: false, renderScope: String.init)
        #expect(result.status == .unavailable && result.reason == .fairnessUnavailable)

        let mixed = try checker().analyze(.all([eventually, .always { before, after in before == after }]),
            initialStates: [0], checkSafetyPrefixes: true, fairnessAvailable: false, renderScope: String.init)
        #expect(mixed.status == .violated && mixed.reason == .violatingSafetyPrefix)
        #expect(mixed.safetyPrefix?.states == [0, 1])
        #expect(mixed.witness == nil)
    }

    @Test("A vacuous initial branch cannot erase an independent fair behavior")
    func distinguishesFairStarts() throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: [0, 1, 2],
            transitions: [0: [.init(source: 0, action: 0, target: 1)]],
            fairness: [(1, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 },
            enabledness: [1: [0: true, 1: true, 2: false]])
        let vacuous: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .eventually { _, _ in false }
        let conditional: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .conditional(
            { state, _ in state == 0 }, then: vacuous, else: .eventually { state, _ in state == 2 })
        let omitted = try checker.analyze(conditional, initialStates: [0], renderScope: String.init)
        #expect(omitted.status == .vacuous)
        let inhabited = try checker.analyze(conditional, initialStates: [0, 2], renderScope: String.init)
        #expect(inhabited.status == .satisfied)
        let failure = try checker.analyze(vacuous, initialStates: [0, 2], renderScope: String.init)
        #expect(failure.status == .violated)
        #expect(failure.witness?.prefix == [2] && failure.witness?.cycle == [2, 2])
    }

    @Test("Incomplete transition graphs stay unavailable and predicate failures propagate")
    func preservesFailures() throws {
        let result = try checker().analyze(.always { _, _ in throw PredicateError.evaluated },
            initialStates: [0], isComplete: false, renderScope: String.init)
        #expect(result.status == .unavailable)
        #expect(result.reason == .incompleteExploration)
        #expect(throws: PredicateError.self) {
            try checker().analyze(.always { _, _ in throw PredicateError.evaluated },
                initialStates: [0], renderScope: String.init)
        }
    }

    @Test("Mixed temporal compositions retain the initial branch of a violating transition")
    func composesTransitionAndStateClaims() throws {
        let condition: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .conditional(
            { state, next in
                if state != next { throw PredicateError.evaluated }
                return state == 0
            },
            then: .all([
                .always { before, after in
                    if before >= 10 { throw PredicateError.evaluated }
                    return before <= after
                },
                .eventually { state, next in
                    if state != next { throw PredicateError.evaluated }
                    return state == 0
                }
            ]),
            else: .all([
                .eventually { state, _ in state == 10 },
                .always { before, after in
                    if before < 10 { throw PredicateError.evaluated }
                    return before == after
                }
            ]))
        let result = try checker().analyze(condition, initialStates: [0, 10], renderScope: String.init)
        #expect(result.status == .violated)
        #expect(result.witness?.prefix == [10, 11])
        #expect(result.witness?.prefixActions == [0])
        #expect(result.witness?.cycle == [11, 11])
    }

    @Test("Transition conditions do not evaluate malformed or rootless graphs")
    func rejectsInvalidGraphs() throws {
        let condition: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .always { _, _ in
            throw PredicateError.evaluated
        }
        let invalid = TemporalGraphAdapter<Int, Int, Int>(states: [0],
            transitions: [0: [.init(source: 0, action: 0, target: 1)]],
            fairness: [], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let result = try invalid.analyze(condition, initialStates: [0], renderScope: String.init)
        #expect(result.status == .unavailable)
        #expect(result.reason == .invalidGraphTopology)
        #expect(try checker().analyze(condition, initialStates: [], renderScope: String.init).reason
            == .missingInitialStateIdentity)
    }
}
