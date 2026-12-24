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
///
/// The search itself is the machine generated from the `ShortestTraceSearch` model, which TLC checks.
/// The model numbers states and edge positions from one; this function translates at its boundary.
package func shortestTrace(offsets: [Int], targets: [Int], initial: [Int], goal: Int) throws -> (start: Int, edges: [Int])? {
    let stateCount = offsets.count - 1
    guard (0..<stateCount).contains(goal) else { return nil }
    let configuration = ShortestTraceSearch.Configuration(
        stateCount: stateCount, offsets: offsets, targets: targets.map { $0 + 1 }, initial: initial.map { $0 + 1 },
        goal: goal + 1)
    var machine = try ShortestTraceSearch.Machine.makeMachine(configuration: configuration)
    _ = try withoutPicking { try machine.runToCompletion(maximumSteps: configuration.stepBound) }
    guard machine.state.found, let start = machine.state.trace.first else { return nil }
    // The first entry of `traceEdges` belongs to the initial state, which no edge leads to.
    return (start - 1, machine.state.traceEdges.dropFirst().map { $0 - 1 })
}
