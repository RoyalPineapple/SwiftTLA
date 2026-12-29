@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

@Suite(.serialized)
struct TemporalJudgeSelfCheckTests {
    private typealias Search = SwiftTLAEngineModels.TemporalJudgeSelfCheck.Interleaving

    /// SwiftTLA-checker-tlc/TemporalCases.tla, Problems[n]. Claim 2 in expected/verdicts.csv.
    /// RefFairness.Keeps counts named moves only. RefTrace.Replayable reserves zero for implicit stutter.
    private enum Problem: Int, CaseIterable, Sendable {
        case chain = 1, weakExit = 2, strongExit = 3, impossible = 4, terminal = 9, explicit = 22

        var configuration: Search.Configuration {
            switch self {
            case .chain:
                // The goal is reachable, but a behavior can stutter at 1 forever.
                .init(offsets: [0, 1, 2, 2], targets: [2, 3], labels: [1, 2], strong: [], takes: [], enabled: [],
                      target: 3, expected: 2, expectedLoop: [1], expectedEdges: [0])
            case .weakExit, .strongExit:
                // CSR order is 1→2, 1→3, 2→1. Only the second edge takes Exit, the third takes Back.
                // The fair cycle under weak Exit is impossible under strong Exit.
                .init(offsets: [0, 2, 3, 3], targets: [2, 3, 1], labels: [1, 3, 2], strong: [self == .strongExit, false],
                      takes: [false, false, true, false, false, true], enabled: [true, false, false, true, false, false],
                      target: 3, expected: self == .weakExit ? 2 : 1, expectedLoop: self == .weakExit ? [2, 1] : [],
                      expectedEdges: self == .weakExit ? [1, 3] : [])
            case .impossible:
                // Promise 9 is enabled, but neither the explicit loop nor implicit stutter can take it.
                .init(offsets: [0, 1], targets: [1], labels: [1], strong: [true], takes: [false], enabled: [true],
                      target: 2, expected: 3, expectedLoop: [], expectedEdges: [])
            case .terminal:
                .init(offsets: [0, 0], targets: [], labels: [], strong: [], takes: [], enabled: [],
                      target: 1, expected: 1, expectedLoop: [], expectedEdges: [])
            case .explicit:
                // The weak promise forces the explicit self-edge. Returning stutter would lose the fair action.
                .init(offsets: [0, 1], targets: [1], labels: [1], strong: [false], takes: [true], enabled: [true],
                      target: 2, expected: 2, expectedLoop: [1], expectedEdges: [1])
            }
        }
    }

    @Test("The owned judge reaches the frozen answer and returns its fair evidence", arguments: Problem.allCases)
    private func referenceAnswers(_ problem: Problem) throws {
        let report = try CheckRequest<Search>("temporalJudge", configuration: problem.configuration,
            checking: Set(Search.Property.allCases), deadlock: nil).checkReport(maximumStates: 5_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.safetyViolations.isEmpty, "\(problem): \(report)")
        guard case .reached = graph.reachabilityResults[.received] else {
            Issue.record("No answer for \(problem): \(report)")
            return
        }
        try checkTerminals(graph, for: problem)
        let claims: Set<Search.Property> = [.answers, .judge(.loops(.finishes)), .judge(.lassos(.answers))]
        #expect(Set(graph.temporalResults.keys) == claims)
        for claim in claims {
            #expect(graph.temporalResults[claim]?.status == .satisfied, "\(problem): \(claim): \(report)")
        }
    }

    private func checkTerminals(_ graph: ReachabilityGraph<Search>, for problem: Problem) throws {
        let transitions = graph.transitions
        var machine = try Search.makeMachine(configuration: problem.configuration)
        for state in graph.states {
            machine.snapshot = state
            let model = try machine._systemModel()
            let outgoing = try #require(transitions[state])
            let terminal = outgoing.isEmpty
            #expect(terminal == model.answered)
            if terminal {
                #expect(model.started && model.requested && model.supplied && !model.fault)
            }
        }
    }

    @Test("Removing scheduler fairness permits endless stutter before an answer")
    func requiresFairScheduling() throws {
        let problem = Problem.explicit
        let report = try CheckRequest<Search>("noPromise", configuration: problem.configuration,
            checking: [.answers], deadlock: nil, behavior: .initialAndNext).checkReport(maximumStates: 5_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        try checkTerminals(graph, for: problem)
        let result = try #require(graph.temporalResults[.answers])
        #expect(result.status == .violated, "\(report)")
        #expect(result.reason == .violatingFairLasso)
        let trace = try #require(result.witness)
        var machine = try Search.makeMachine(configuration: problem.configuration)
        try #require(trace.prefix.first == machine.snapshot)
        try #require(trace.prefix.last == trace.cycle.first)
        try #require(trace.cycle.first == trace.cycle.last)
        try #require(!trace.cycleActions.isEmpty)
        #expect(trace.cycleActions.allSatisfy { $0 == nil })
        for (states, actions) in [(trace.prefix, trace.prefixActions), (trace.cycle, trace.cycleActions)] {
            try #require(states.count == actions.count + 1)
            for (action, target) in zip(actions, states.dropFirst()) {
                if let action {
                    let successor = try machine.successor(for: action, matching: target)
                    machine = try #require(successor)
                } else {
                    try #require(machine.snapshot == target)
                }
                let model = try machine._systemModel()
                #expect(!model.answered && !model.fault)
            }
        }
        // The loop stutters even though the scheduler has a real step it could take.
        let enabled = try machine.successors()
        #expect(enabled.contains { $0.machine.snapshot != machine.snapshot })
    }

    @Test("Pinned TLC and native checking agree on the exported temporal judge",
          .enabled(if: pinnedTLCIsInstalled), arguments: Problem.allCases)
    private func exportedAnswers(_ problem: Problem) throws {
        let scenario = CheckRequest<Search>("temporalJudge", configuration: problem.configuration,
            checking: Set(Search.claimSwiftNames.keys), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "SelfChecks/TemporalJudgeSelfCheck",
            id: "temporal-judge-\(problem.rawValue)", maximumStates: 5_000,
            importing: ["EngineGraphs", "TemporalClaims", "PathSearch", "TarjanSplitter", "GroupJudge",
                        "FairLoopSearch", "FairCycleSearch", "LassoSearch", "TemporalJudge"], captureFailures: false)
    }
}
