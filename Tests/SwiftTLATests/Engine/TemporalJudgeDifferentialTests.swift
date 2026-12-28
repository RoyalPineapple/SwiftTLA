import Foundation
@testable import SwiftTLA
import Testing

struct TemporalJudgeDifferentialTests {
    private typealias Graph = TemporalJudgeDifferentialGraph

    /// Set SWIFTTLA_TEMPORAL_RECORDS to a different file on each revision, then compare
    /// the JSON lines byte for byte. The short run still checks every claim shape in CI.
    @Test("Temporal verdicts and counterexamples agree on whether a fair run exists")
    func seededGraphs() throws {
        let path = ProcessInfo.processInfo.environment["SWIFTTLA_TEMPORAL_RECORDS"]
        let count = path == nil ? 32 : 4_096
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var records = Data()
        for seed in 0..<count {
            let graph = Graph(seed: seed)
            let judge = graph.judge()
            let inhabited = try judge.hasFairBehavior(initialStates: graph.roots)
            let results = try graph.analyses(judge)
            let weak = try graph.violation(judge, strong: false)
            let strong = try graph.violation(judge, strong: true)
            // A finite safety violation stands on its own. Every temporal formula
            // above it quantifies over the same population, including either root branch.
            for result in results.prefix(9) {
                try #require((result.status == .vacuous) == !inhabited, "seed \(seed)")
                try #require((result.status == .violated) == (result.witness != nil), "seed \(seed)")
                try #require(result.status != .unavailable, "seed \(seed)")
            }
            for witness in results.compactMap(\.witness) + [weak, strong].compactMap({ $0 }) {
                try #require(graph.roots.contains(witness.prefix.first ?? -1), "seed \(seed)")
                try #require(witness.prefix.last == witness.cycle.first, "seed \(seed)")
                try #require(witness.cycle.first == witness.cycle.last, "seed \(seed)")
                try #require(!witness.cycleActions.isEmpty, "seed \(seed)")
                try replay(graph, witness.prefix, witness.prefixActions)
                try replay(graph, witness.cycle, witness.cycleActions)
            }
            if path != nil {
                let record = TemporalJudgeDifferentialRecord(input: graph, hasFairBehavior: inhabited,
                    weakViolation: weak.map(TemporalJudgeDifferentialRecord.Trace.init),
                    strongViolation: strong.map(TemporalJudgeDifferentialRecord.Trace.init),
                    analyses: results.map(TemporalJudgeDifferentialRecord.Analysis.init))
                records.append(try encoder.encode(record))
                records.append(0x0A)
            }
        }
        if let path { try records.write(to: URL(fileURLWithPath: path), options: .atomic) }
    }

    private func replay(_ graph: Graph, _ states: [Int], _ actions: [Int?]) throws {
        try #require(states.count == actions.count + 1, "seed \(graph.seed)")
        for (index, action) in actions.enumerated() {
            let source = states[index], target = states[index + 1]
            if let action {
                let present = graph.rows[source].contains { $0.action == action && $0.target == target }
                try #require(present, "seed \(graph.seed) step \(index)")
            } else {
                try #require(source == target, "seed \(graph.seed) step \(index)")
            }
        }
    }

    @Test("A fair return keeps an intermittent exit optional only under weak fairness")
    func intermittentExit() throws {
        for strong in [false, true] {
            let judge = Graph.Judge(states: [0, 1, 2], transitions: [
                0: [.init(source: 0, action: 2, target: 2), .init(source: 0, action: 1, target: 1)],
                1: [.init(source: 1, action: 1, target: 0)]
            ], fairness: [(1, false), (2, strong)], matches: { $0 == $1 },
                actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
            let answer = try judge.analyze(.eventually { state, _ in state == 2 }, initialStates: [0], renderScope: String.init)
            #expect(answer.status == (strong ? .satisfied : .violated))
            if strong {
                #expect(answer.witness == nil)
            } else {
                #expect(answer.witness?.cycle == [0, 1, 0])
                #expect(answer.witness?.cycleActions == [1, 1])
            }
        }
    }

    @Test("A promise enabled only before filtering changes a stutter counterexample to vacuity")
    func filteredPromise() throws {
        for enabled in [false, true] {
            let judge = Graph.Judge(states: [0], transitions: [:], fairness: [(1, false)], matches: { $0 == $1 },
                actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 }, enabledness: [1: [0: enabled]])
            let inhabited = try judge.hasFairBehavior(initialStates: [0])
            let result = try judge.analyze(.eventually { _, _ in false }, initialStates: [0], renderScope: String.init)
            #expect(inhabited == !enabled)
            #expect(result.status == (enabled ? .vacuous : .violated))
            #expect(result.reason == (enabled ? .noFairBehavior : .violatingFairLasso))
            if enabled {
                #expect(result.witness == nil)
            } else {
                #expect(result.witness?.cycleActions == [nil])
            }
        }
    }

    @Test("Invalid input prevents a temporal verdict before the claim can run")
    func invalidGraphs() throws {
        let cases: [([Int], Bool, Int?, Int, TemporalDiagnosticReason)] = [
            ([], false, nil, 1, .incompleteExploration), ([], true, nil, 1, .missingInitialStateIdentity),
            ([1], true, 1, 0, .missingInitialStateIdentity), ([0], true, nil, 1, .invalidGraphTopology),
            ([0], true, nil, 0, .unknownAction)
        ]
        for (roots, complete, action, target, reason) in cases {
            let judge = Graph.Judge(states: [0], transitions: [0: [.init(source: 0, action: action, target: target)]],
                fairness: [], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
            let result = try judge.analyze(.eventually { _, _ in false }, initialStates: roots,
                isComplete: complete, renderScope: String.init)
            #expect(result == TemporalAnalysis<Int, Int?>(status: .unavailable, reason: reason))
        }
    }
}
