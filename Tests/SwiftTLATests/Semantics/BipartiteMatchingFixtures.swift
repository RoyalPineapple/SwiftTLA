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
