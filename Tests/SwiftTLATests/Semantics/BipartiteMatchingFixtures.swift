/// The matching `TLCTraceParser.matchesUnordered` found before the `BipartiteMatching` machine replaced
/// it, by recursive augmenting paths (Kuhn). It is kept here only as the witness the generated machine
/// is compared with. Vertices are numbered from zero; `candidates[l]` lists the right vertices left
/// vertex `l` may take, in the order they are tried. Returns the owner of each matched right vertex when
/// every left vertex is matched, and nil at the first left vertex with no augmenting path.
func handWrittenMatching(candidates: [[Int]]) -> [Int: Int]? {
    var owners: [Int: Int] = [:]
    func assign(_ index: Int, visited: inout Set<Int>) -> Bool {
        for candidate in candidates[index] where visited.insert(candidate).inserted {
            if let previous = owners[candidate], !assign(previous, visited: &visited) { continue }
            owners[candidate] = index
            return true
        }
        return false
    }
    let matched = candidates.indices.allSatisfy { index in
        var visited = Set<Int>()
        return assign(index, visited: &visited)
    }
    return matched ? owners : nil
}

/// Whether some injection takes every left vertex to one of its candidates, by trying every assignment.
/// Independent of any search order.
func bruteForceMatchingExists(candidates: [[Int]], rightCount: Int) -> Bool {
    func extend(_ left: Int, used: Set<Int>) -> Bool {
        left == candidates.count
            || (0..<rightCount).contains { right in
                !used.contains(right) && candidates[left].contains(right) && extend(left + 1, used: used.union([right]))
            }
    }
    return extend(0, used: [])
}

enum BipartiteGraphs {
    /// Every bipartite graph with `leftCount` left and `rightCount` right vertices, numbered from zero,
    /// candidates in increasing order.
    static func all(leftCount: Int, rightCount: Int) -> [[[Int]]] {
        (0..<(1 << (leftCount * rightCount))).map { edges in
            (0..<leftCount).map { left in
                (0..<rightCount).filter { right in edges & (1 << (left * rightCount + right)) != 0 }
            }
        }
    }
}
