// Five definitions of the transitive closure of a relation, checked to agree on every relation over 1...N
// for N up to 3.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TransitiveClosure/TransitiveClosure.tla

import SwiftTLA
import SwiftTLAMacros

/// The published configuration checks only the module's two assumptions.
@TLAName("TransitiveClosure") @TLAModel
package struct TransitiveClosureModel {
    /// `s R t`: one ordered pair of a relation.
    package struct Edge: Hashable, Sendable {
        package let from: Int
        package let to: Int
    }

    /// Every node that an edge of `relation` starts or ends at.
    static func support(_ relation: Set<Edge>) -> Set<Int> {
        Set(relation.map { edge in edge.from }).union(Set(relation.map { edge in edge.to }))
    }

    static func pairs(_ nodes: Set<Int>) -> Set<Edge> {
        Set(nodes.flatMap { from in nodes.map { to in Edge(from: from, to: to) } })
    }

    /// `TC1`: `s` reaches `t` along a path of at most `|S| + 1` nodes.
    static func pathClosure(_ relation: Set<Edge>) -> Set<Edge> {
        /// Every sequence of at most `length` nodes.
        func paths(_ nodes: Set<Int>, _ length: Int) -> Set<[Int]> {
            guard length > 0 else { return Set([[]]) }
            let shorter = paths(nodes, length - 1)
            return shorter.union(Set(shorter.flatMap { path in nodes.map { node in path + [node] } }))
        }
        let nodes = support(relation)
        let candidates = paths(nodes, nodes.count + 1)
        return pairs(nodes).filter { pair in
            candidates.contains { path in
                path.count > 1 && path.first == pair.from && path.last == pair.to
                    && (0..<(path.count - 1)).allSatisfy { i in relation.contains(Edge(from: path[i], to: path[i + 1])) }
            }
        }
    }

    /// `R ** T`: the pairs joined through a node in both supports.
    static func compose(_ left: Set<Edge>, _ right: Set<Edge>) -> Set<Edge> {
        let middle = support(left).intersection(support(right))
        return Set(support(left).flatMap { from in support(right).map { to in Edge(from: from, to: to) } }).filter { pair in
            middle.contains { node in left.contains(Edge(from: pair.from, to: node)) && right.contains(Edge(from: node, to: pair.to)) }
        }
    }

    /// `TC2`: `R ∪ R**R ∪ …`, one composition for each node of the support after the first.
    static func powerClosure(_ relation: Set<Edge>) -> Set<Edge> {
        func closure(_ n: Int) -> Set<Edge> {
            guard n > 0 else { return relation }
            return closure(n - 1).union(compose(closure(n - 1), relation))
        }
        return relation.isEmpty ? [] : closure(support(relation).count - 1)
    }

    /// `TC3`: square the relation until squaring adds nothing.
    ///
    /// Each squaring that adds something adds a pair of the support, so the support's pairs
    /// bound the rounds; the bound only proves the recursion ends and never stops it early.
    static func squaringClosure(_ relation: Set<Edge>) -> Set<Edge> {
        func closure(_ current: Set<Edge>, _ rounds: Int) -> Set<Edge> {
            let squared = compose(current, current)
            guard rounds > 0, !squared.isSubset(of: current) else { return current }
            return closure(current.union(squared), rounds - 1)
        }
        return closure(relation, pairs(support(relation)).count)
    }

    /// `TC4`: Warshall's algorithm, one intermediate node at a time.
    static func warshallClosure(_ relation: Set<Edge>) -> Set<Edge> {
        func through(_ remaining: Set<Int>) -> Set<Edge> {
            guard !remaining.isEmpty else { return relation }
            let node = #choose(from: remaining) { _ in true }
            let reached = through(remaining.subtracting([node]))
            return reached.union(pairs(support(relation)).filter { pair in
                reached.contains(Edge(from: pair.from, to: node)) && reached.contains(Edge(from: node, to: pair.to))
            })
        }
        return through(support(relation))
    }

    /// `TC5`: the closure asked for one pair, reading the relation one pair at a time on `nodes`.
    static func reaches(_ relation: Set<Edge>, _ nodes: Set<Int>, from: Int, to: Int) -> Bool {
        func related(_ s: Int, _ t: Int) -> Bool { relation.contains(Edge(from: s, to: t)) }
        func reachable(_ n: Int, _ node: Int) -> Bool {
            guard n > 0 else { return related(from, node) }
            return reachable(n - 1, node) || nodes.contains { other in reachable(n - 1, other) && related(other, node) }
        }
        return nodes.contains(from) && nodes.contains(to) && reachable(nodes.count - 1, to)
    }

    /// Every relation on `1...n` for `n` from 0 to 3.
    static func relations() -> Set<Set<Edge>> {
        Set((0...3).flatMap { n in Set.all(subsetsOf: pairs(Set(1..<(n + 1)))) })
    }

    @Assumption var definitionsAgree: Bool {
        Self.relations().allSatisfy { relation in
            Self.pathClosure(relation) == Self.powerClosure(relation)
                && Self.powerClosure(relation) == Self.squaringClosure(relation)
                && Self.squaringClosure(relation) == Self.warshallClosure(relation)
        }
    }

    @Assumption var testAgreesWithPaths: Bool {
        Self.relations().allSatisfy { relation in
            let nodes = Self.support(relation)
            let closure = Self.pathClosure(relation)
            return nodes.allSatisfy { from in nodes.allSatisfy { to in
                Self.reaches(relation, nodes, from: from, to: to)
                    == closure.contains(Edge(from: from, to: to))
            } }
        }
    }
}
