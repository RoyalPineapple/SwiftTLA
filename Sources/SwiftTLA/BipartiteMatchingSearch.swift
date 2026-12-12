/// A matching of every left vertex of a bipartite graph to its own right vertex, found by augmenting paths.
///
/// Vertices are numbered from zero. `candidates[l]` lists the right vertices, below `rightCount`, that
/// left vertex `l` may take, in the order they are tried. Returns the right vertex matched to each left
/// vertex, or nil when no matching gives every left vertex a partner. With as many right vertices as
/// left ones, that is a bijection.
///
/// The search is the machine generated from the `BipartiteMatching` model, which TLC checks. The model
/// numbers vertices from one; this function translates at its boundary.
package func bipartiteMatching(candidates: [[Int]], rightCount: Int) throws -> [Int]? {
    let state = try BipartiteMatching.run(.init(candidates: candidates.map { $0.map { $0 + 1 } }, rightCount: rightCount))
    return state.failed ? nil : state.partner.map { $0 - 1 }
}
