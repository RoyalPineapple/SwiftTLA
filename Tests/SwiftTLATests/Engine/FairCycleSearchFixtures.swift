@testable import SwiftTLA
@testable import struct SwiftTLAEngineModels.FairCycleSearchSelfCheck
import Testing

/// One input of the fair cycle search, in the terms the liveness checker has: nodes numbered from one in state order,
/// each with its edges, and fairness conditions numbered from one.
struct FairCycleProblem: CustomStringConvertible {
    struct Edge {
        let target: Int
        /// The place of the edge's action in action order; the stutter edge ranks after every action.
        let rank: Int
        /// For each condition, whether the edge takes its action.
        let takes: [Bool]
    }

    let edges: [[Edge]]
    let strong: [Bool]
    /// For each node and condition, whether the condition's action is enabled there.
    let enabled: [[Bool]]
    let required: Set<Int>
    let root: Int

    var description: String {
        "edges \(edges.map { $0.map { "\($0.target)/\($0.rank)/\($0.takes)" } }) strong \(strong) enabled \(enabled) "
            + "required \(required.sorted()) root \(root)"
    }

    var configuration: FairCycleSearchSelfCheck.Configuration {
        let flat = edges.joined()
        return .init(
            offsets: edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: flat.map(\.target), ranks: flat.map(\.rank), strong: strong,
            takes: Array(flat.map(\.takes).joined()), enabled: Array(enabled.joined()),
            required: (1...edges.count).map { required.contains($0) }, root: root)
    }

    /// A random problem: up to `nodes` nodes, up to three edges each plus the stutter edge, up to `conditions`
    /// conditions, and random enabledness, taking and required nodes.
    static func random(nodes: Int, conditions: Int, using generator: inout SeededGenerator) -> Self {
        let count = Int.random(in: 1...nodes, using: &generator)
        let conditionCount = Int.random(in: 0...conditions, using: &generator)
        func bits() -> [Bool] { (0..<conditionCount).map { _ in Bool.random(using: &generator) } }
        let edges: [[Edge]] = (1...count).map { node in
            (0..<Int.random(in: 0...3, using: &generator)).map { _ in
                Edge(target: Int.random(in: 1...count, using: &generator),
                     rank: Int.random(in: 1...3, using: &generator), takes: bits())
            } + [Edge(target: node, rank: 4, takes: Array(repeating: false, count: conditionCount))]
        }
        return .init(
            edges: edges, strong: bits(), enabled: (1...count).map { _ in bits() },
            required: Set((1...count).filter { _ in Int.random(in: 0..<4, using: &generator) == 0 }),
            root: Int.random(in: 1...count, using: &generator))
    }
}

/// A cycle as nodes from the root back to it, and the ranks of the edges between them.
struct FoundFairCycle: Equatable, CustomStringConvertible {
    let nodes: [Int]
    let ranks: [Int]
    var description: String { "\(nodes) \(ranks)" }
}

/// The shortest fair closed walk from the root with at most `limit` edges, and of those the first in node order, then
/// in rank order, found by checking fairness on each complete walk.
func enumeratedFairCycle(_ problem: FairCycleProblem, limit: Int) -> FoundFairCycle? {
    func isFair(_ nodes: [Int], _ edges: [FairCycleProblem.Edge]) -> Bool {
        guard problem.required.isEmpty || nodes.contains(where: problem.required.contains) else { return false }
        return problem.strong.indices.allSatisfy { condition in
            let taken = edges.contains { $0.takes[condition] }
            let enabledSomewhere = nodes.contains { problem.enabled[$0 - 1][condition] }
            let disabledSomewhere = nodes.contains { !problem.enabled[$0 - 1][condition] }
            return taken || (problem.strong[condition] ? !enabledSomewhere : disabledSomewhere)
        }
    }
    var walks: [(nodes: [Int], edges: [FairCycleProblem.Edge])] = [([problem.root], [])]
    for _ in 1...limit {
        walks = walks.flatMap { walk in
            problem.edges[walk.nodes[walk.nodes.count - 1] - 1].map { edge in
                (walk.nodes + [edge.target], walk.edges + [edge])
            }
        }
        let fair = walks.filter { $0.nodes.last == problem.root && isFair($0.nodes, $0.edges) }
            .map { FoundFairCycle(nodes: $0.nodes, ranks: $0.edges.map(\.rank)) }
        if let first = fair.min(by: { lhs, rhs in
            lhs.nodes != rhs.nodes ? lhs.nodes.lexicographicallyPrecedes(rhs.nodes)
                : lhs.ranks.lexicographicallyPrecedes(rhs.ranks)
        }) {
            return first
        }
    }
    return nil
}

/// The finite holder supplies the question and observes the answer from the actual output handler.
func generatedFairCycle(_ problem: FairCycleProblem) throws -> FoundFairCycle? {
    let configuration = problem.configuration
    var machine = try _CheckedSubject<FairCycleSearchSelfCheck>(configuredWith: configuration)
    _ = try machine.sendTakingOnlyOutcome(.begin)
    let result = try machine._liveState
    try #require(result.answers == 1)
    guard result.found else {
        try #require(result.cycle.isEmpty && result.cycleEdges.isEmpty)
        return nil
    }
    return FoundFairCycle(nodes: result.cycle, ranks: result.cycleEdges.map { configuration.ranks[$0 - 1] })
}

extension FairCycleSearchSelfCheck.Configuration {
    var question: FairCycleSearch.Action {
        .find(graph: .init(count: offsets.count - 1, offsets: offsets, targets: targets, initial: []),
              ranks: ranks, fairness: .init(strong: strong, takes: takes, enabled: enabled),
              required: .init(members: required), root: root)
    }

    /// A step limit no run reaches. There are at most `nodeCount * 2 * 3^conditionCount` configurations. Each is taken
    /// once, each edge of its node takes one step and leaving its node one; writing the cycle takes one step for each
    /// configuration on it. The count saturates at `Int.max` instead of overflowing.
    var stepBound: Int {
        func times(_ lhs: Int, _ rhs: Int) -> Int {
            let (product, overflow) = lhs.multipliedReportingOverflow(by: rhs)
            return overflow ? Int.max : product
        }
        let configurations = strong.indices.reduce(times(offsets.count - 1, 2)) { count, _ in times(count, 3) }
        let steps = times(configurations, 2 * targets.count + 4)
        return steps > Int.max - 8 ? Int.max : steps + 8
    }
}

/// The unbounded question is sent by a holder in production. Run the member directly here to corrupt its state
/// for the invariant audits and to check independent requests against the same waiting instance.
@discardableResult
func askForCycle(_ configuration: FairCycleSearchSelfCheck.Configuration,
                 on machine: inout FairCycleSearch) throws -> FairCycleSearch.Output {
    var schedule = _TurnOrder(guarded: false)
    var replies: [FairCycleSearch.Output] = []
    try MachineRun.run(&machine, input: configuration.question, schedule: &schedule) { outputs, _ in
        replies.append(contentsOf: outputs)
    }
    try #require(schedule.execution.inputCommitted && schedule.execution.committed + 1 <= configuration.stepBound)
    try #require(!machine.searching)
    try #require(replies.count == 1)
    return replies[0]
}

func completedSearch(_ configuration: FairCycleSearchSelfCheck.Configuration) throws -> FairCycleSearch {
    var machine = try FairCycleSearch(configuredWith: .init())
    try askForCycle(configuration, on: &machine)
    return machine
}
