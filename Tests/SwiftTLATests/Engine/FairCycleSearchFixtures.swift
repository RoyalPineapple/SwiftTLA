@testable import SwiftTLA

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

    var configuration: FairCycleSearch.Configuration {
        let conditions = strong.count
        let flat = edges.joined()
        return .init(
            nodeCount: edges.count,
            offsets: edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: flat.map(\.target), ranks: flat.map(\.rank), conditionCount: conditions, strong: strong,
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

/// What `LivenessChecker.makeCycle` returned before the `FairCycleSearch` machine replaced it, over node numbers.
/// Kept here only as the witness the generated machine is compared with: breadth first over the full configuration,
/// the state, whether a required state was visited, and the sets of conditions taken, disabled and enabled.
func handWrittenFairCycle(_ problem: FairCycleProblem) -> FoundFairCycle? {
    struct Configuration: Hashable {
        let state: Int
        let visitedRequiredState: Bool
        let takenActions: Set<Int>
        let disabledActions: Set<Int>
        let enabledActions: Set<Int>
    }
    struct Path { let states: [Int]; let ranks: [Int] }
    let scopes = Set(problem.strong.indices)
    let root = problem.root

    func cyclePathOrder(_ lhs: Path, _ rhs: Path) -> Bool {
        if lhs.states != rhs.states { return lhs.states.lexicographicallyPrecedes(rhs.states) }
        return lhs.ranks.lexicographicallyPrecedes(rhs.ranks)
    }
    func advance(_ configuration: Configuration, state: Int, edge: FairCycleProblem.Edge?) -> Configuration {
        let taken = edge.map { edge in Set(scopes.filter { edge.takes[$0] }) } ?? []
        let disabled = Set(scopes.filter { !problem.enabled[state - 1][$0] })
        let present = Set(scopes.filter { problem.enabled[state - 1][$0] })
        return Configuration(
            state: state,
            visitedRequiredState: configuration.visitedRequiredState || problem.required.contains(state),
            takenActions: configuration.takenActions.union(taken),
            disabledActions: configuration.disabledActions.union(disabled),
            enabledActions: configuration.enabledActions.union(present))
    }
    func isFair(_ configuration: Configuration) -> Bool {
        guard problem.required.isEmpty || configuration.visitedRequiredState else { return false }
        return problem.strong.indices.allSatisfy { scope in
            problem.strong[scope]
                ? configuration.takenActions.contains(scope) || !configuration.enabledActions.contains(scope)
                : configuration.takenActions.contains(scope) || configuration.disabledActions.contains(scope)
        }
    }

    let start = Configuration(state: root, visitedRequiredState: false, takenActions: [], disabledActions: [],
                              enabledActions: [])
    let initial = advance(start, state: root, edge: nil)
    var frontier: [Configuration: Path] = [initial: Path(states: [root], ranks: [])]
    var seen = frontier
    while !frontier.isEmpty {
        var next: [Configuration: Path] = [:]
        var completed: [Path] = []
        for (configuration, path) in frontier {
            for edge in problem.edges[configuration.state - 1] {
                let nextConfiguration = advance(configuration, state: edge.target, edge: edge)
                let nextPath = Path(states: path.states + [edge.target], ranks: path.ranks + [edge.rank])
                if nextConfiguration.state == root, isFair(nextConfiguration) {
                    completed.append(nextPath)
                    continue
                }
                guard let previous = seen[nextConfiguration] else {
                    seen[nextConfiguration] = nextPath
                    if let pending = next[nextConfiguration], cyclePathOrder(nextPath, pending) {
                        next[nextConfiguration] = nextPath
                    } else if next[nextConfiguration] == nil {
                        next[nextConfiguration] = nextPath
                    }
                    continue
                }
                if nextPath.ranks.count == previous.ranks.count, cyclePathOrder(nextPath, previous) {
                    seen[nextConfiguration] = nextPath
                    next[nextConfiguration] = nextPath
                }
            }
        }
        if let shortest = completed.min(by: cyclePathOrder) {
            return FoundFairCycle(nodes: shortest.states, ranks: shortest.ranks)
        }
        frontier = next
    }
    return nil
}

/// The shortest fair closed walk from the root with at most `limit` edges, and of those the first in node order, then
/// in rank order, found by listing every closed walk. It shares nothing with either search: it reads fairness off the
/// whole walk, as the definition says.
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

/// What a run of the generated machine found.
func generatedFairCycle(_ problem: FairCycleProblem) throws -> FoundFairCycle? {
    let configuration = problem.configuration
    let state = try FairCycleSearch.run(configuration)
    guard state.found else { return nil }
    return FoundFairCycle(nodes: state.cycle, ranks: state.cycleEdges.map { configuration.ranks[$0 - 1] })
}
