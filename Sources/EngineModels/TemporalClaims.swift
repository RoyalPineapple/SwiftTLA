import SwiftTLA
import SwiftTLADeclarations

/// Nodes of a temporal formula in preorder. A leaf has no children. A conditional has two.
/// The last three questions are also used by refinement on a finished graph.
@TLAShared
package enum TemporalKind: String, CaseIterable, Hashable, Sendable {
    case always, eventually, alwaysEventually, eventuallyAlways, leadsTo, eventuallyIfEver
    case all, conditional, collected, fairBehavior, weakPromise, strongPromise
}

/// The truth table of one node. State predicates include the implicit stutter.
/// Move predicates use the graph's explicit edge numbers, including repeated edges.
@TLAShared
package struct TemporalNode: Hashable, Sendable {
    package let kind: TemporalKind
    package let children: Int
    package let states: [Bool]
    package let moves: [Bool]
    package let trigger: [Bool]
}

/// State numbers identify concrete states. Two different states may have the same ordering rank.
/// Action ranks start with the implicit stutter's rank at position zero, after all named actions.
@TLAShared
package struct TemporalGraph: Hashable, Sendable {
    package let graph: StateGraph
    package let fairness: Fairness
    package let stateRanks: [Int]
    package let actionRanks: [Int]
}

@TLAShared
package enum TemporalGraphFailure: String, CaseIterable, Hashable, Sendable {
    case none, incomplete, initials, topology, actions
}

@TLAShared
package struct TemporalFrame: Hashable, Sendable {
    package let node: Int
    package let completed: Int
    package let roots: [Int]
    package let alternate: [Int]
    package let pending: TemporalResult
    package let selected: Bool
    package let safety: Bool
}

/// The same ordering throughout the search. A tie keeps the candidate already seen.
@TLALibrary
package enum TemporalOrder {
    package static func graphFailure(complete: Bool, initials: Bool, topology: Bool, actions: Bool) -> TemporalGraphFailure {
        !complete ? .incomplete : (!initials ? .initials : (!topology ? .topology : (!actions ? .actions : .none)))
    }

    /// Compare equal-length keys. Splitting the interval keeps deep traces off the call stack.
    package static func difference(_ lhs: [Int], _ rhs: [Int], from: Int, to: Int) -> Int {
        let middle = from + (to - from) / 2
        let left = from + 1 < to ? Self.difference(lhs, rhs, from: from, to: middle) : to
        return from == to ? to : (from + 1 == to ? (lhs[from] == rhs[from] ? to : from)
            : (left < middle ? left : Self.difference(lhs, rhs, from: middle, to: to)))
    }

    package static func earlier(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        let first = Self.difference(lhs, rhs, from: 0, to: lhs.count)
        return first < lhs.count && lhs[first] < rhs[first]
    }

    /// The common root of path and loop appears once in Trace. Only identical concrete
    /// paths let action ranks decide. Distinct states of equal rank keep discovery order.
    package static func prefers(_ candidate: Trace, over best: Trace, states: [Int], actions: [Int]) -> Bool {
        let sameStates = candidate.path == best.path && candidate.loop == best.loop
        return best.path.isEmpty || (candidate.path.count != best.path.count ? candidate.path.count < best.path.count
            : (candidate.loop.count != best.loop.count ? candidate.loop.count < best.loop.count
                : (sameStates
                    ? Self.earlier(candidate.edges.map { edge in actions[edge] }, best.edges.map { edge in actions[edge] })
                    : Self.earlier((candidate.path + candidate.loop).map { node in states[node - 1] },
                                   (best.path + best.loop).map { node in states[node - 1] }))))
    }

    /// Arrival review has already seen the other candidates in this breadth-first layer.
    /// Declaration order takes priority over length, then the judge's source and move order.
    package static func prefersArrival(leaf: Int, level: Int, source: Int, overLeaf: Int, overLevel: Int,
                                       overSource: Int, earlierMove: Bool) -> Bool {
        leaf != overLeaf ? leaf < overLeaf : (level != overLevel ? level < overLevel
            : (source != overSource ? source < overSource : earlierMove))
    }

    /// Report traces break equal lengths by their rendered text.
    package static func prefersReport(length: Int, over previous: Int, earlier: Bool) -> Bool {
        length < previous || (length == previous && earlier)
    }
}

/// One lasso question. An empty via or visit array means there is no obligation.
/// A full array of false bits is an obligation that cannot be met.
@TLAShared
package struct LassoRegion: Hashable, Sendable {
    package let first: [Bool]
    package let via: [Bool]
    package let second: [Bool]
    package let visit: [Bool]
    package let allowed: [Bool]
    package let stutter: [Bool]
}

/// The predicate closures stay on the outside. Only ask for a node after
/// reaching that branch, and only on the states reached from its own starts.
@TLAShared
package struct TemporalClause: Hashable, Sendable {
    package let kind: TemporalKind
    package let children: Int
}

@TLAShared
package struct TemporalResult: Hashable, Sendable {
    package let status: TemporalStatus
    package let trace: Trace
    /// One-based index of the selected conjunct, zero when returning the whole formula.
    package let conjunct: Int
    package let fair: [Set<Int>]
    package let rejected: [Set<Int>]
    package let reportsFairness: Bool
}

/// A raw prefix has no physical edge in the retained row. Keep its confirmation
/// receipt together with the scope of any siblings preceding that predicate.
@TLAShared
package struct BoundaryReceipt: Hashable, Sendable {
    package let visit: Int
    package let source: Int
    package let leaf: Int
    package let leading: Bool
}
