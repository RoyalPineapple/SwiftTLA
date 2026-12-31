@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// One component for the verdict: nodes numbered from one, the edges inside it, and fairness conditions.
private struct ComponentProblem: CustomStringConvertible {
    let edges: [[(target: Int, takes: [Bool])]]
    let strong: [Bool]
    let enabled: [[Bool]]

    var description: String {
        "edges \(edges.map { $0.map { "\($0.target)/\($0.takes)" } }) strong \(strong) enabled \(enabled)"
    }

    var configuration: FairLoopSearchSelfCheck.Configuration {
        let flat = edges.joined()
        return .init(
            offsets: edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: flat.map(\.target), strong: strong,
            takes: Array(flat.map(\.takes).joined()), enabled: Array(enabled.joined()))
    }

    static func random(using generator: inout SeededGenerator) -> Self {
        let count = Int.random(in: 1...4, using: &generator)
        let conditions = Int.random(in: 0...3, using: &generator)
        func bits() -> [Bool] { (0..<conditions).map { _ in Int.random(in: 0..<3, using: &generator) == 0 } }
        return .init(
            edges: (1...count).map { _ in
                (0..<Int.random(in: 0...3, using: &generator)).map { _ in
                    (Int.random(in: 1...count, using: &generator), bits())
                }
            },
            strong: (0..<conditions).map { _ in Bool.random(using: &generator) },
            enabled: (1...count).map { _ in (0..<conditions).map { _ in Bool.random(using: &generator) } })
    }
}

/// The two retry controls exercise different parts of the same production invariant.
extension SwiftTLAEngineModels.FairLoopSearch {
    func withRetry(_ part: Set<Int>, of group: Set<Int>) -> Self {
        Self(splitter: splitter, judge: judge, searching: searching, graph: graph, fairness: fairness,
             meeting: meeting, waiting: waiting, retry: part, fair: fair, rejected: [group])
    }
}

private enum Decision: Equatable {
    case fair, unfair
    case reducible(Set<Int>)
}

private func generatedDecision(_ problem: ComponentProblem) throws -> Decision {
    let input = problem.configuration
    let all = Set(1...problem.edges.count)
    var judge = SwiftTLAEngineModels.GroupJudge()
    judge.load(graph: .init(count: all.count, offsets: input.offsets, targets: input.targets, initial: []),
               fairness: .init(strong: input.strong, takes: input.takes, enabled: input.enabled))
    judge.judge(all)
    let reply = try #require(judge._said.first)
    #expect(judge._said.count == 1)
    switch reply {
    case .fair(let group):
        #expect(group == all)
        return .fair
    case .unfair(let group):
        #expect(group == all)
        return .unfair
    case .retry(let group, let part):
        #expect(group == all)
        return .reducible(part)
    }
}

struct GroupJudgeModelTests {
    @Test("the first strong condition that fails decides, and its enabled states are removed")
    func firstFailingStrongConditionDecides() throws {
        // Condition 1 is weak and fails; condition 2 is strong, enabled in node 2 and never taken.
        let problem = ComponentProblem(
            edges: [[(2, [false, false])], [(1, [false, false])]], strong: [false, true],
            enabled: [[true, false], [true, true]])
        #expect(try generatedDecision(problem) == .reducible([1]))
    }

    @Test("on a strongly connected component the verdict matches the fair cycles the cycle search finds")
    func agreesWithTheFairCyclesOfTheComponent() throws {
        var generator = SeededGenerator(state: 0xC0_3D1C9)
        for _ in 0..<1_000 {
            let random = ComponentProblem.random(using: &generator)
            // A cycle through every node makes the component strongly connected.
            let count = random.edges.count
            let conditions = random.strong.count
            let problem = ComponentProblem(
                edges: random.edges.enumerated().map { node, edges in
                    edges + [((node + 1) % count + 1, Array(repeating: false, count: conditions))]
                },
                strong: random.strong, enabled: random.enabled)
            let cycles = try (1...count).map { root in
                try generatedFairCycle(FairCycleProblem(
                    edges: problem.edges.enumerated().map { node, edges in
                        edges.map { FairCycleProblem.Edge(target: $0.target, rank: 1, takes: $0.takes) }
                            + [FairCycleProblem.Edge(target: node + 1, rank: 2,
                                                     takes: Array(repeating: false, count: conditions))]
                    },
                    strong: problem.strong, enabled: problem.enabled, required: [], root: root))
            }
            switch try generatedDecision(problem) {
            case .fair:
                // A walk through every node and edge is fair, so every node lies on a fair cycle.
                #expect(cycles.allSatisfy { $0 != nil }, "\(problem)")
            case .unfair:
                // A weak condition is enabled everywhere and never taken: no cycle inside the component is fair.
                #expect(cycles.allSatisfy { $0 == nil }, "\(problem)")
            case .reducible(let remaining):
                // No fair cycle visits a node where the failing strong condition is enabled.
                #expect(cycles.allSatisfy { cycle in cycle.map { Set($0.nodes).isSubset(of: remaining) } ?? true },
                        "\(problem)")
            }
        }
    }

    @Test("The first failing strong promise determines the reduction even if another promise would remove different states")
    func preservesConditionOrder() throws {
        let problem = ComponentProblem(edges: [[(2, [false, false])], [(1, [false, false])]],
            strong: [true, true], enabled: [[true, false], [false, true]])
        #expect(try generatedDecision(problem) == .reducible([2]))
    }

    @Test("Fairness rejects a missing weak move and a retry that keeps the whole group")
    func rejectsCorruptedVerdict() throws {
        typealias Search = SwiftTLAEngineModels.FairLoopSearch
        let graph = SwiftTLAEngineModels.StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [])
        let promises = SwiftTLAEngineModels.Fairness(strong: [true, false], takes: [false, false], enabled: [false, true])
        let initial = try _CheckedSubject<Search>(configuredWith: .init())._systemModel()
        let forged = Search(splitter: initial.splitter, judge: initial.judge, searching: initial.searching,
            graph: graph, fairness: promises, meeting: initial.meeting, waiting: initial.waiting,
            retry: initial.retry, fair: [[1]], rejected: initial.rejected)
        #expect(!forged.fairGroupsAreFair)
        #expect(forged.keeps(1, in: [1]))
        #expect(!forged.keeps(2, in: [1]))
        let wrongPart = initial.withRetry([3], of: [1, 2])
        #expect(!wrongPart.retriesShrink)
    }

    @Test("the model keeps its invariants and always ends on small components")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0xC0_3D1C8)
        for _ in 0..<60 {
            let problem = ComponentProblem.random(using: &generator)
            let report = try CheckRequest<_CheckedSubject<FairLoopSearchSelfCheck>>(
                "verdict", configuration: problem.configuration,
                checking: Set(_CheckedSubject<FairLoopSearchSelfCheck>.Property.allCases), deadlock: nil).checkReport(maximumStates: 10_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(problem): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.receivesAnswer]?.status == .satisfied, "\(problem)")
        }
    }
}
