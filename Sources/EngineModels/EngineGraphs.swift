import SwiftTLA
import SwiftTLADeclarations

/// One state of the author's model, numbered from one in the order the check admits it. The engine models
/// number states this one way, so a state's number means the same on every wire.
@TLAShared
package struct StateID: Hashable, Sendable {
    package let number: Int
}

/// Some states of the author's model: `members[n - 1]` says whether state `n` is in the set.
@TLAShared
package struct StateSet: Hashable, Sendable {
    package let members: [Bool]
}

/// The states a check admitted and the moves between them, numbered from one, and where the model starts.
/// The moves that leave state `n` are positions `offsets[n - 1] + 1` through `offsets[n]` of `targets`.
@TLAShared
package struct StateGraph: Hashable, Sendable {
    package let count: Int
    package let offsets: [Int]
    package let targets: [Int]
    package let initial: [Int]
}

/// One claim of the author's model, numbered from one in declaration order.
@TLAShared
package struct ClaimID: Hashable, Sendable {
    package let number: Int
}

/// Some goals (`@Reachable` claims) of the author's model, numbered from one in declaration order:
/// `members[g - 1]` says whether goal `g` is in the set.
@TLAShared
package struct GoalSet: Hashable, Sendable {
    package let members: [Bool]
}

/// Some invariants of the author's model, numbered from one in the order the check names them:
/// `members[i - 1]` says whether invariant `i` is in the set.
@TLAShared
package struct InvariantSet: Hashable, Sendable {
    package let members: [Bool]
}

/// What exploring found that breaks a claim. A finding is an arrival that first broke one or more invariants,
/// numbered from one in the order found; `sources[k - 1]` is the state it came from, zero for an initial arrival.
/// `firstBreaks[i - 1]` is the finding that first broke invariant `i`, zero for none. `stop` is the first state the
/// model stops in, zero for none. `lead` and `leadStop` are what a check that ends at its first finding reports: a
/// finding's number, or else the state of a stop, zero for neither.
@TLAShared
package struct Findings: Hashable, Sendable {
    package let sources: [Int]
    package let firstBreaks: [Int]
    package let stop: Int
    package let lead: Int
    package let leadStop: Int
}

/// Some of the fields a global freeze watches, numbered from one in the order the check names them:
/// `members[f - 1]` says whether field `f` is in the set.
@TLAShared
package struct FieldSet: Hashable, Sendable {
    package let members: [Bool]
}

/// What a check says about each goal: the goals some state met are reached. Any other goal is unreached when the
/// search went through every state it could reach, and undecided when it stopped early.
@TLAShared
package struct GoalReport: Hashable, Sendable {
    package let reached: GoalSet
    package let searchedAll: Bool
}

/// A run of the author's model: a path from an initial state, and the loop at its end when it goes on forever.
@TLAShared
package struct Trace: Hashable, Sendable {
    package let path: [Int]
    package let loop: [Int]
    /// One move per adjacent pair in path + loop. Each is a one-based position in the original graph's
    /// targets, or zero for an implicit stutter. A nonempty loop ends back at the last state of the path.
    package let edges: [Int]
}

/// The fairness the author asked for: one condition for each fairness mark, in declaration order.
/// Condition `c` (from one) is strong when `strong[c - 1]`. With `k` conditions, the edge at position `e` of
/// `targets` (from zero) takes it when `takes[e * k + c - 1]`, and it is enabled at state `n` when
/// `enabled[(n - 1) * k + c - 1]`: the layout FairLoopSearch and GroupJudge use today.
@TLAShared
package struct Fairness: Hashable, Sendable {
    package let strong: [Bool]
    package let takes: [Bool]
    package let enabled: [Bool]
}

/// The end of exploration, passed from the frontier to the caller through Explore and Checker.
@TLAShared
package enum ExplorationOutcome: String, CaseIterable, Hashable, Sendable {
    case running, exhausted, violation, reachability, evaluationFailure, stateLimit, noInitialStates
}

/// Result of judging one temporal claim on a completed graph.
@TLAShared
package enum TemporalStatus: String, CaseIterable, Hashable, Sendable {
    case satisfied, violated, unavailable, vacuous
}

/// Why a check could not decide a claim.
@TLAShared
package enum Reason: String, CaseIterable, Hashable, Sendable {
    case stateLimit, statesExcluded, searchStopped
    /// The model has temporal claims, and this check left one undecided.
    case temporalClaimsUnchecked
    /// No fair behavior exists, so a claim about every fair behavior says nothing.
    case noFairBehavior
}

/// What a check says about one claim. A broken claim carries a trace the author's code has replayed.
@TLAShared
package enum Verdict: Hashable, Sendable {
    case holds
    case broken(trace: Trace)
    case undecided(reason: Reason)
}

/// A finite graph whose nodes are numbered from one, as the engine models number them.
///
/// The edges that leave node `n` are positions `offsets[n] + 1` through `offsets[n + 1]` of `targets`, in order,
/// where positions also count from one. An edge may repeat and may lead to its own source.
@TLAShared
package struct NumberedGraph: Hashable, Sendable {
    package let count: Int
    /// One entry for each node and one more: the number of edges that leave earlier nodes.
    package let offsets: [Int]
    package let targets: [Int]
}

/// The operators the graph models share. Nodes and edge positions count from one. The bodies are ordinary Swift, so
/// they index the arrays from zero.
@TLALibrary
package enum EngineGraphs {
    /// Goals absent from the stored prefix have not been reached.
    package static func met(_ reached: GoalSet, goals: Int) -> GoalSet {
        GoalSet(members: (0..<goals).map { goal in goal < reached.members.count && reached.members[goal] })
    }

    /// Index a confirmed prefix or its loop without materializing their concatenation.
    package static func state(at index: Int, in trace: Trace) -> Int {
        index < trace.path.count ? trace.path[index] : trace.loop[index - trace.path.count]
    }

    /// Edge identities are physical, one-based slots. A target that occurs
    /// elsewhere in the graph does not validate this slot.
    package static func connects(_ edge: Int, from source: Int, to destination: Int, in graph: StateGraph) -> Bool {
        source > 0 && source <= graph.count && destination > 0 && destination <= graph.count
            && graph.offsets[source - 1] < edge && edge <= graph.offsets[source]
            && graph.targets[edge - 1] == destination
    }

    /// The prefix of a behavior may observe a stutter before a real move.
    /// Finite evidence must use actual edges. A silent loop has just one edge.
    package static func implicitStep(at index: Int, pathCount: Int, loopCount: Int) -> Bool {
        loopCount > 0 && (index + 1 < pathCount || (index + 1 == pathCount && loopCount == 1))
    }

    /// One run of edges for each node, in node order, and every target is a node.
    package static func isGraph(_ graph: NumberedGraph) -> Bool {
        graph.count >= 0 && graph.offsets.count == graph.count + 1
            && graph.offsets[0] == 0 && graph.offsets[graph.count] == graph.targets.count
            && (0..<graph.count).allSatisfy { node in graph.offsets[node] <= graph.offsets[node + 1] }
            && (0..<graph.targets.count).allSatisfy { edge in
                graph.targets[edge] >= 1 && graph.targets[edge] <= graph.count
            }
    }

    /// The position of the first edge that leaves `node`. It is one more than `lastEdge` when no edge does.
    package static func firstEdge(of node: Int, in graph: NumberedGraph) -> Int {
        graph.offsets[node - 1] + 1
    }

    /// The position of the last edge that leaves `node`.
    package static func lastEdge(of node: Int, in graph: NumberedGraph) -> Int {
        graph.offsets[node]
    }

    /// The node that the edge at `edge` leads to.
    package static func target(of edge: Int, in graph: NumberedGraph) -> Int {
        graph.targets[edge - 1]
    }
}
