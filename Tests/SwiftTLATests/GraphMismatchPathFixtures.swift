import UpstreamParity

/// The breadth-first search `graphMismatchTraces` ran before the `ShortestTraceSearch` machine replaced
/// it. It is kept here only as the witness the generated search is compared with: initial states in key
/// order, edges of each state in edge order, and the first way found to each state.
func handWrittenGraphPath(to target: CanonicalStateKey, in graph: CanonicalGraph) throws -> [GraphTraceStep] {
    let outgoing = Dictionary(grouping: graph.edges.sorted(), by: \.source)
    var frontier = graph.initialStateKeys.sorted()
    var visited = graph.initialStateKeys
    var previous: [CanonicalStateKey: CanonicalEdge] = [:]
    var index = 0
    while index < frontier.count && !visited.contains(target) {
        let source = frontier[index]
        index += 1
        for edge in outgoing[source] ?? [] where visited.insert(edge.target).inserted {
            previous[edge.target] = edge
            frontier.append(edge.target)
        }
    }
    guard visited.contains(target) else {
        throw EvidenceFormatError.invalidField(record: target.canonicalEncoding, field: "reachable mismatch state")
    }
    var state = target
    var reversed: [GraphTraceStep] = []
    while let edge = previous[state] {
        reversed.append(.init(state: state, action: edge.action))
        state = edge.source
    }
    reversed.append(.init(state: state, action: nil))
    return Array(reversed.reversed())
}

/// Small canonical graphs over one integer variable `x`.
enum MismatchGraphs {
    static func states(_ count: Int) -> [CanonicalState] {
        (0..<count).map { CanonicalState(bindings: ["x": .integer($0)]) }
    }

    /// Every graph on three states whose edges are a subset of the nine ordered pairs, each labelled by
    /// one of two actions, from every nonempty set of initial states.
    static func everyThreeStateGraph() throws -> [CanonicalGraph] {
        let states = states(3)
        var graphs: [CanonicalGraph] = []
        for mask in 0..<(1 << 9) {
            let edges = (0..<9).filter { mask & (1 << $0) != 0 }.map { pair in
                CanonicalEdge(source: states[pair / 3].key, action: pair % 2 == 0 ? "a" : "b",
                              target: states[pair % 3].key)
            }
            for initial in 1..<(1 << 3) {
                graphs.append(try CanonicalGraph(initialStates: (0..<3).filter { initial & (1 << $0) != 0 }.map { states[$0] },
                                                 states: states, edges: edges))
            }
        }
        return graphs
    }

    /// A graph on `count` states with parallel edges under different actions and self-loops.
    static func random(count: Int, using generator: inout SeededGenerator) throws -> CanonicalGraph {
        let states = states(count)
        let edges = (0..<Int.random(in: 0...(3 * count), using: &generator)).map { _ in
            CanonicalEdge(source: states[Int.random(in: 0..<count, using: &generator)].key,
                          action: ["a", "b", "c"][Int.random(in: 0..<3, using: &generator)],
                          target: states[Int.random(in: 0..<count, using: &generator)].key)
        }
        let initial = states.filter { _ in Int.random(in: 0..<4, using: &generator) == 0 }
        return try CanonicalGraph(initialStates: initial.isEmpty ? [states[0]] : initial, states: states, edges: edges)
    }
}
