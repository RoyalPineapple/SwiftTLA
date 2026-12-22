/// Directed graphs for the liveness algorithm models: `successors[s - 1]` lists the targets of state `s`
/// (numbered from one) in the order a search reads them. A target may repeat and may be the state itself.
enum LivenessGraphs {
    /// A graph on `count` states with about `density` edges per state, in random order, repeats allowed.
    static func random(count: Int, density: Int, using generator: inout SeededGenerator) -> [[Int]] {
        (0..<count).map { _ in
            (0..<Int.random(in: 0...density, using: &generator)).map { _ in Int.random(in: 1...count, using: &generator) }
        }
    }
}

/// The strongly connected components by their definition, unordered: two states are in one component
/// when each reaches the other. Reachability is the transitive closure of the edges, with every state
/// reaching itself.
func mutualReachabilityClasses(_ successors: [[Int]]) -> Set<Set<Int>> {
    let count = successors.count
    var reaches = (0..<count).map { source in
        (0..<count).map { target in source == target || successors[source].contains(target + 1) }
    }
    for middle in 0..<count {
        for source in 0..<count where reaches[source][middle] {
            for target in 0..<count where reaches[middle][target] { reaches[source][target] = true }
        }
    }
    return Set((0..<count).map { state in
        Set((0..<count).filter { reaches[state][$0] && reaches[$0][state] }.map { $0 + 1 })
    })
}
