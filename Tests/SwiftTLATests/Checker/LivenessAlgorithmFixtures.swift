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

/// The strongly connected components `LivenessChecker.stronglyConnectedComponents` computed before the
/// `StronglyConnectedComponents` machine replaced it, over state numbers with every state and edge
/// allowed. Kept here only as the witness the generated machine is compared with: Tarjan's algorithm
/// with roots in number order and edges in list order, components in the order they finish.
func handWrittenComponents(_ successors: [[Int]]) -> [Set<Int>] {
    var indices: [Int: Int] = [:]
    var stack: [Int] = []
    var onStack: Set<Int> = []
    var components: [Set<Int>] = []
    var pending: [(state: Int, successors: ArraySlice<Int>, lowlink: Int)] = []

    func discover(_ state: Int) {
        let index = indices.count
        indices[state] = index
        stack.append(state)
        onStack.insert(state)
        pending.append((state, ArraySlice(successors[state - 1]), index))
    }

    for root in successors.indices.map({ $0 + 1 }) where indices[root] == nil {
        discover(root)
        while !pending.isEmpty {
            let current = pending.count - 1
            if let target = pending[current].successors.popFirst() {
                if let targetIndex = indices[target] {
                    if onStack.contains(target) {
                        pending[current].lowlink = min(pending[current].lowlink, targetIndex)
                    }
                } else {
                    discover(target)
                }
                continue
            }
            let completed = pending.removeLast()
            if completed.lowlink == indices[completed.state] {
                var component: Set<Int> = []
                while let node = stack.popLast() {
                    onStack.remove(node)
                    component.insert(node)
                    if node == completed.state { break }
                }
                components.append(component)
            }
            if !pending.isEmpty {
                let parent = pending.count - 1
                pending[parent].lowlink = min(pending[parent].lowlink, completed.lowlink)
            }
        }
    }
    return components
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
