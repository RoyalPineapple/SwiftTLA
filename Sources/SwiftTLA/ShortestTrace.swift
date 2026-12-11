/// A shortest trace in a finished graph of numbered states, found by breadth-first search.
///
/// States are numbered from zero. The edges that leave state `s` are positions `offsets[s]..<offsets[s + 1]`
/// of `targets`, so `offsets` has one entry more than there are states. The search admits the initial
/// states in their order, reads each state's edges in position order and keeps the first way it finds
/// to each state. Exploration in the same order discovers each state by the same edge, so the trace is
/// the one its found-from chain gives.
///
/// Returns the initial state the trace starts from and the positions of its edges, or nil when `goal`
/// is not reachable. This is the only trace search over a graph in the product.
func shortestTrace(offsets: [Int], targets: [Int], initial: [Int], goal: Int) -> (start: Int, edges: [Int])? {
    let stateCount = offsets.count - 1
    guard (0..<stateCount).contains(goal) else { return nil }
    var visited = Array(repeating: false, count: stateCount)
    // The state each state was found from and the edge it was found by; -1 for an initial state.
    var parent = Array(repeating: -1, count: stateCount)
    var parentEdge = Array(repeating: -1, count: stateCount)
    var queue: [Int] = []
    for state in initial where !visited[state] {
        visited[state] = true
        queue.append(state)
    }
    var head = 0
    search: while !visited[goal], head < queue.count {
        let source = queue[head]
        head += 1
        for position in offsets[source]..<offsets[source + 1] where !visited[targets[position]] {
            let target = targets[position]
            visited[target] = true
            parent[target] = source
            parentEdge[target] = position
            if target == goal { break search }
            queue.append(target)
        }
    }
    guard visited[goal] else { return nil }
    var edges: [Int] = []
    var current = goal
    while parentEdge[current] >= 0 {
        edges.append(parentEdge[current])
        current = parent[current]
    }
    return (current, edges.reversed())
}
