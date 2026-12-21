/// Directed graphs over nodes numbered from one, as the compile-time algorithm models read them:
/// `successors[n - 1]` lists the targets of node `n` in increasing order, without repeats.
enum NumberedDependencies {
    /// Every graph on `count` nodes, edges to the node itself included.
    static func all(count: Int) -> [[[Int]]] {
        (0..<(1 << (count * count))).map { edges in
            (0..<count).map { source in
                (0..<count).filter { target in edges & (1 << (source * count + target)) != 0 }.map { $0 + 1 }
            }
        }
    }

    /// A graph on `count` nodes with about `density` edges per node. With `acyclic`, every edge leads to
    /// a node with a smaller number.
    static func random(count: Int, density: Int, acyclic: Bool, using generator: inout SeededGenerator) -> [[Int]] {
        (1...max(count, 1)).prefix(count).map { source in
            let limit = acyclic ? source - 1 : count
            guard limit > 0 else { return [] }
            return Set((0..<Int.random(in: 0...density, using: &generator)).map { _ in
                Int.random(in: 1...limit, using: &generator)
            }).sorted()
        }
    }
}

/// The closure by its definition: start from the seeds and add every successor of a member until
/// nothing changes. Nodes numbered from one; the result has one flag for each node.
func leastClosedSet(_ successors: [[Int]], seeds: [Int]) -> [Bool] {
    var reached = [Bool](repeating: false, count: successors.count)
    for seed in seeds { reached[seed - 1] = true }
    var changed = true
    while changed {
        changed = false
        for (source, targets) in successors.enumerated() where reached[source] {
            for target in targets where !reached[target - 1] {
                reached[target - 1] = true
                changed = true
            }
        }
    }
    return reached
}
