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

/// The variable-initialization ordering `CompiledLowerer.orderedInitializations` ran before the
/// `DependencyOrder` machine replaced it, over declaration numbers. It is kept here only as the witness
/// the generated machine is compared with. It returns the declarations placed before a stall, and the
/// cycle, which is empty when every declaration was placed.
func handWrittenInitializationOrder(_ dependencies: [[Int]]) -> (order: [Int], cycle: [Int]) {
    let declarationOrder = Array(dependencies.indices.map { $0 + 1 })
    var dependencies = Dictionary(uniqueKeysWithValues: declarationOrder.map { ($0, Set(dependencies[$0 - 1])) })
    var ordered: [Int] = []
    var remaining = Set(declarationOrder)
    while remaining.isEmpty == false {
        guard let next = declarationOrder.first(where: {
            remaining.contains($0) && dependencies[$0, default: []].isDisjoint(with: remaining)
        }) else {
            var path: [Int] = []
            var positions: [Int: Int] = [:]
            var current = declarationOrder.first(where: remaining.contains)
            var cycle: [Int] = []
            while let variable = current {
                if let start = positions[variable] {
                    cycle = Array(path[start...]) + [variable]
                    break
                }
                positions[variable] = path.count
                path.append(variable)
                current = declarationOrder.first {
                    remaining.contains($0) && dependencies[variable, default: []].contains($0)
                }
            }
            return (ordered, cycle)
        }
        ordered.append(next)
        remaining.remove(next)
        dependencies.removeValue(forKey: next)
    }
    return (ordered, [])
}

/// The search for recursive local operators `CompiledLowerer` ran before the `ReachableClosure` machine
/// replaced it, over operator numbers. Kept here only as a witness.
func handWrittenRecursiveOperators(_ successors: [[Int]]) -> Set<Int> {
    let localIDs = Set(successors.indices.map { $0 + 1 })
    let dependencies = Dictionary(uniqueKeysWithValues: localIDs.map { ($0, Set(successors[$0 - 1])) })
    return Set(localIDs.filter { start in
        var pending = Array(dependencies[start, default: []])
        var visited: Set<Int> = []
        while let current = pending.popLast() {
            if current == start { return true }
            guard visited.insert(current).inserted else { continue }
            pending.append(contentsOf: dependencies[current, default: []])
        }
        return false
    })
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
