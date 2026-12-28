import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ConditionalTemporalTests {
    private typealias Condition = TemporalCondition<@Sendable (Int, Int) throws -> Bool>
    private enum PredicateError: Error { case evaluated }

    private func checker() -> TemporalGraphAdapter<Int, Int, Int> {
        let transitions = [0: [2], 1: [2]]
        return .init(states: [0, 1, 2], transitions:
            Dictionary(uniqueKeysWithValues: transitions.map { source, targets in
                (source, targets.map { GraphEdge(source: source, action: 0, target: $0) })
            }),
            fairness: [], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
    }

    @Test("conditional properties select each initial state's branch across merged paths")
    func retainsInitialBranch() throws {
        let condition = Condition.conditional({ state, _ in state == 0 },
            then: .eventually { state, _ in state == 0 }, else: .eventually { state, _ in state == 1 })
        let result = try checker().analyze(condition, initialStates: [0, 1], renderScope: String.init)
        #expect(result.status == .satisfied)
    }

    @Test("a conditional counterexample starts in the initial state that selected its branch")
    func retainsWitnessOrigin() throws {
        let condition = Condition.conditional({ state, _ in state == 0 },
            then: .eventually { state, _ in state == 1 }, else: .eventually { state, _ in state == 1 })
        let result = try checker().analyze(condition, initialStates: [0, 1], renderScope: String.init)
        #expect(result.status == .violated)
        #expect(result.witness?.prefix.first == 0)
    }

    @Test("unselected branches and states unreachable from a selected branch are not evaluated")
    func skipsUnselectedEvaluation() throws {
        let condition = Condition.conditional({ state, _ in state == 0 }, then: .all([
            .always { state, _ in
                if state == 1 { throw PredicateError.evaluated }
                return true
            },
            .conditional({ state, _ in state == 0 }, then: .eventually { state, _ in state == 0 },
                else: .always { _, _ in throw PredicateError.evaluated })
        ]), else: .always { _, _ in true })
        #expect(try checker().analyze(condition, initialStates: [0, 1], renderScope: String.init).status == .satisfied)
    }

    @Test("conditional guard failures propagate and incomplete graphs remain unavailable")
    func preservesFailures() throws {
        let condition = Condition.conditional({ _, _ in throw PredicateError.evaluated },
            then: .all([]), else: .all([]))
        #expect(throws: PredicateError.self) {
            try checker().analyze(condition, initialStates: [0], renderScope: String.init)
        }
        let result = try checker().analyze(condition, initialStates: [0], isComplete: false, renderScope: String.init)
        #expect(result.status == .unavailable)
        #expect(result.reason == .incompleteExploration)
    }

    @Test("generated conditional claims preserve typed identities, fairness, export, and actionable traces")
    func generatedClaims() throws {
        let scenario = try #require(ConditionalTemporalClaims.scenarios().first)
        let run = try NativeScenarioRun(scenario, maximumStates: 20)
        try run.validateExpectations()
        let graph = try scenario.explore(maximumStates: 20)
        #expect(graph.temporalResults[.startsHere]?.status == .satisfied)
        #expect(graph.temporalResults[.settlesAfterZero]?.status == .satisfied)
        #expect(graph.temporalResults[.convergesFromZero]?.status == .satisfied)
        let failure = try #require(graph.temporalResults[.missesOtherInitial])
        #expect(failure.status == .violated)
        #expect(failure.witness?.prefix.first?.state.value == 0)
        guard case .violated(let trace) = run.native.checks.properties["missesOtherInitial"] else {
            Issue.record("Expected the conditional counterexample")
            return
        }
        try trace.validate(in: #require(run.native.graph).graph)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.tla.contains(
            "startsHere == IF value = 0 THEN <>(value = 0) ELSE IF value = 1 THEN <>(value = 1) ELSE []FALSE\n"))
        #expect(rendered.tlaBundle.tla.contains("missesOtherInitial == IF value = 0 THEN <>(value = 1) ELSE <>(value = 2)\n"))
    }

    @Test("Swift rejects incomplete composed properties and non-Boolean temporal predicates")
    func rejectsInvalidSwiftUsage() throws {
        let build = try buildExternalConsumer("InvalidModelProperty")
        #expect(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        for line in [85, 88, 89, 90, 91] {
            #expect(errors.contains { $0.contains("InvalidModelProperty.swift:\(line):") },
                "Missing composed temporal rejection: \(errors.joined(separator: "\n"))")
        }
    }
}
