import SwiftTLA
import SwiftTLAMacros

/// Find reachable states in breadth-first order, and reconstruct a shortest trace from an initial state to a chosen goal.
///
/// ## What the engine needs
///
/// A state graph describes the model's possible steps. When a check finds a bad state, the reader needs a sequence of actions that gets there from the initial states. A shortest sequence is often easier to investigate. This algorithm also makes that choice reproducible when several paths have equal length.
///
/// The caller numbers the states starting at 1 and translates an immutable graph into integer arrays. Edges leaving state `s` occupy `offsets[s - 1]..<offsets[s]` in the Swift array `targets`. An edge ID starts at 1 and identifies the original action and position within the graph. The caller retains the actual states and actions. Initial states are supplied in order and may repeat.
///
/// `goal == 0` means visit the entire reachable graph. Otherwise the goal is a state ID. The search stops when that state has been visited.
///
/// ## The breadth-first search
///
/// Breadth-first search keeps a first-in, first-out queue of discovered states. All initial states have level 1. Each new state has a level one greater than the state that discovered it. The next state to expand is the oldest unexpanded state in the queue, so the search expands all shorter paths before longer ones.
///
/// - `admit` and `admitState` read initial states in order and append each unique initial state.
/// - `take` advances `head`, making the next queued state `current`.
/// - `scan` reads each outgoing edge of `current` in order. `discover` records a target's level, its first parent and the edge from its parent, then appends it to the queue.
/// - A level of zero means unvisited. The recorded parent and edge of a visited state remain its first-discovered route.
/// - When the goal is found, `startTrace` allocates one trace entry per level of the goal. `extendTrace` follows the parent links backward and writes the trace at those levels.
///
/// Consider roots [A, B] with edges A to C and B to C. Both give a one-step trace to C. The first root is expanded first, so A is the parent recorded for C.
///
/// ## Result and checks
///
/// `found` identifies a visited nonzero goal. `trace` is the chosen sequence of state IDs starting with an initial state. `traceEdges` gives the edge that reached each corresponding state, with zero at the first state. A goal of zero explores every reachable state and writes no trace.
///
/// The invariants check unique queue entries, level order, root and edge tie-breaks, and discovery order. They check that fully expanded states have all successors visited and that earlier levels have been handled when the goal is found. They also check that the trace follows exactly the recorded parent links and ends at an initial state during its backward construction. These facts give a shortest trace with deterministic choice among equal lengths. `terminates` checks that the finite traversal and reconstruction end under the model's fairness assumption.
///
/// The steps of `ReachabilityGraph.trace(to:)` (ReachabilityGraph.swift) and where each one is here:
///
/// | Statement of `trace(to:)`                                           | Here |
/// |---------------------------------------------------------------------|------|
/// | `guard transitions.index(forKey: target) != nil \|\| ...`           | the caller |
/// | `let root = inGraph ? target : predecessors[target]?.source`, `guard let root` | the caller; `goal` is the number of `root` |
/// | `var queue = initialOrder`                                          | `admit`, `admitState`: `queue.append(candidate)`, in the order of `initial` |
/// | `var visited = Set(queue)`                                          | `admitState`: `level[candidate] = 1`; visited means a level above zero. A state listed twice is appended once: `trace(to:)` appends it twice, and expanding it again visits nothing new, so the trace is the same |
/// | `var paths: [Snapshot: (source, action)] = [:]`                     | `parent`, `parentEdge`, zero for no entry |
/// | `var index = 0`                                                     | `head = 0` |
/// | `while !visited.contains(root), index < queue.count`                | `take`: `head < queue.count && !found`; `admitState` sets `found` when the goal is an initial state |
/// | `let source = queue[index]`, `index += 1`                           | `take`: `head += 1`, `current = queue[head]` |
/// | `for edge in transitions[source] ?? []`, in list order              | `take`: `edge = offsets[current]`; `scan`: `candidate = targets[edge + 1]` while `edge < offsets[current + 1]` |
/// | `where visited.insert(edge.target).inserted`                        | `scan`: `level[candidate] == 0` goes to `discover`; otherwise `edge += 1` and the next edge |
/// | `paths[edge.target] = (source, edge.action)`                        | `discover`: `parent[candidate] = current`, `parentEdge[candidate] = edge + 1`, and `level` one more than `current`'s |
/// | `if edge.target == root { break }`                                  | `discover`: `found = candidate == goal`; `scan` then goes to `take`, whose condition is false |
/// | `queue.append(edge.target)`                                         | `discover`: `queue.append(candidate)`. The goal is appended too; no step takes it, because the search ends |
/// | `guard visited.contains(root) else { throw ... }`                   | the caller, on `found == false` |
/// | `var current = root`, `while let previous = paths[current]`         | `startTrace`: `walker = goal`; `walk`: `walker != 0` |
/// | `path.append((previous.action, current))`, `current = previous.source` | `extendTrace`: `trace[level[walker]] = walker`, `traceEdges[level[walker]] = parentEdge[walker]`, `walker = parent[walker]` |
/// | `path.append((nil, current))`                                       | `extendTrace` on the initial state, whose `parentEdge` is zero |
/// | `path.reverse()`                                                    | none: entries are written at their level, so `trace` is already in initial-first order |
/// | `if !inGraph, let boundary = predecessors[target] { path.append(...) }` | the caller |
///
/// So the model chooses the same trace as `trace(to:)`: initial states in order, sources in queue order,
/// edges in list order, and the first way found to each state.
///
/// Each `@Action` that writes an array element first checks its program counter.
/// The generated machine then updates the array in place.
@Fair
@TLAModel
package struct ShortestTraceSearch {
    package enum Location: String, CaseIterable, Sendable {
        case admit, take, endSearch, finish, admitState, scan, discover, startTrace, walk, extendTrace
        case done = "Done"
    }

    package let stateCount: Int
    /// One entry for each state and one more: the number of edges that leave earlier states.
    package let offsets: [Int]
    package let targets: [Int]
    package let initial: [Int]
    /// The state to find a trace to, or zero to visit every reachable state.
    package let goal: Int

    /// One for an initial state, one more than the level of the state it was found from for any
    /// other visited state, zero for a state not visited.
    private(set) package var level: [Int]
    /// The state each state was found from. Zero for an initial state and for a state not visited.
    private(set) package var parent: [Int]
    /// The position in `targets` of the edge each state was found by. Zero where `parent` is zero.
    private(set) package var parentEdge: [Int]
    /// Visited states in the order of discovery.
    private(set) package var queue: [Int] = []
    /// Initial states read so far. The one read last is `initial[admitted]`.
    private(set) package var admitted: Int = 0
    /// States taken from the queue so far. The one taken last is `queue[head]`.
    private(set) package var head: Int = 0
    /// The state taken last, `queue[head]`: its edges are being read. Zero before the first is taken.
    private(set) package var current: Int = 0
    /// The position in `targets` of the last edge of `current` that has been dealt with.
    private(set) package var edge: Int = 0
    /// The state being considered for a visit: the initial state read last, or the target of the edge
    /// after `edge`.
    private(set) package var candidate: Int = 0
    /// The goal has a level.
    private(set) package var found: Bool = false
    /// The next state to write into the trace, zero when there is none.
    private(set) package var walker: Int = 0
    /// The trace from an initial state to the goal. Empty until the goal is found; then one entry for each
    /// level of the goal, zero until written.
    private(set) package var trace: [Int] = []
    /// For each entry of `trace`, the position in `targets` of the edge that leads to it. Zero for the
    /// initial state and for an entry not yet written.
    private(set) package var traceEdges: [Int] = []
    private(set) package var pc: Location = .admit

    init(stateCount: Int, offsets: [Int], targets: [Int], initial: [Int], goal: Int) {
        self.stateCount = stateCount
        self.offsets = offsets
        self.targets = targets
        self.initial = initial
        self.goal = goal
        level = Array(repeating: 0, count: stateCount)
        parent = Array(repeating: 0, count: stateCount)
        parentEdge = Array(repeating: 0, count: stateCount)
    }

    // The offsets describe one run of edges for each state, in state order, and every number
    // in the graph is a state.
    @Assumption var validConfiguration: Bool {
        let hasOffsetShape = stateCount >= 0 && offsets.count == stateCount + 1
        let hasEndpointOffsets = hasOffsetShape
            && offsets[0] == 0 && offsets[stateCount] == targets.count
        let hasOrderedOffsets = hasEndpointOffsets && (0..<stateCount).allSatisfy { number in
            offsets[number] <= offsets[(number + 1)]
        }
        let hasValidTargets = hasOrderedOffsets && (0..<targets.count).allSatisfy { position in
            targets[position] >= 1 && targets[position] <= stateCount
        }
        let hasValidStarts = hasValidTargets && (0..<initial.count).allSatisfy { position in
            initial[position] >= 1 && initial[position] <= stateCount
        }
        return hasValidStarts && goal >= 0 && goal <= stateCount
    }

    @Action mutating func admit() throws {
        try #when(pc == .admit)
        if admitted < initial.count {
            admitted += 1
            candidate = initial[admitted - 1]
            // An initial state listed twice is admitted once.
            if level[candidate - 1] == 0 {
                pc = .admitState
            }
        } else {
            pc = .take
        }
    }

    @Action mutating func take() throws {
        try #when(pc == .take)
        if head < queue.count && !found {
            head += 1
            current = queue[head - 1]
            edge = offsets[current - 1]
            pc = .scan
        } else {
            pc = .endSearch
        }
    }

    @Action mutating func endSearch() throws {
        try #when(pc == .endSearch)
        if found {
            pc = .startTrace
        } else {
            pc = .finish
        }
    }

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @Action mutating func admitState() throws {
        try #when(pc == .admitState)
        level[candidate - 1] = 1
        queue.append(candidate)
        found = found || candidate == goal
        pc = .admit
    }

    @Action mutating func scan() throws {
        try #when(pc == .scan)
        if found || edge == offsets[current] {
            pc = .take
        } else {
            candidate = targets[edge]
            if level[candidate - 1] == 0 {
                pc = .discover
            } else {
                edge += 1
                pc = .scan
            }
        }
    }

    @Action mutating func discover() throws {
        try #when(pc == .discover)
        level[candidate - 1] = level[current - 1] + 1
        parent[candidate - 1] = current
        parentEdge[candidate - 1] = edge + 1
        queue.append(candidate)
        found = candidate == goal
        edge += 1
        pc = .scan
    }

    @Action mutating func startTrace() throws {
        try #when(pc == .startTrace)
        trace = Array(repeating: 0, count: level[goal - 1])
        traceEdges = Array(repeating: 0, count: level[goal - 1])
        walker = goal
        pc = .walk
    }

    @Action mutating func walk() throws {
        try #when(pc == .walk)
        if walker == 0 {
            pc = .finish
        } else {
            pc = .extendTrace
        }
    }

    @Action mutating func extendTrace() throws {
        try #when(pc == .extendTrace)
        trace[level[walker - 1] - 1] = walker
        traceEdges[level[walker - 1] - 1] = parentEdge[walker - 1]
        walker = parent[walker - 1]
        pc = .walk
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
    }

    @Invariant var cursorsStayInRange: Bool {
        let hasCurrentCursor = (head == 0 && current == 0)
            || (head > 0 && current == queue[head - 1]
                && edge >= offsets[current - 1]
                && edge <= offsets[current])
        return admitted >= 0
            && admitted <= initial.count
            && head >= 0
            && head <= queue.count
            && level.count == stateCount
            && parent.count == stateCount
            && parentEdge.count == stateCount
            && candidate >= 0
            && candidate <= stateCount
            && walker >= 0
            && walker <= stateCount
            && hasCurrentCursor
    }

    // The queue holds exactly the visited states, each one once.
    @Invariant var queueHoldsEachVisitedStateOnce: Bool {
        (0..<queue.count).allSatisfy { position in
            level[queue[position] - 1] > 0
                && queue.filter { number in number == queue[position] }.count == 1
        }
        && (0..<stateCount).allSatisfy { number in
            level[number] == 0 || queue.contains((number + 1))
        }
    }

    // Breadth-first order: levels never fall along the queue, and the frontier spans at most
    // the level of the state being expanded and the next one.
    @Invariant var queueIsInLevelOrder: Bool {
        (1..<(1 < queue.count ? queue.count : 1)).allSatisfy { position in
            level[queue[position - 1] - 1] <= level[queue[position] - 1]
        }
        && (head == 0
            || level[queue[queue.count - 1] - 1] <= level[current - 1] + 1)
    }

    /// All initial states are admitted before the first expansion, in their first-occurrence order. This also
    /// covers a successful search: a shorter path cannot be hidden in an initial state the search skipped.
    @Invariant var initialRootsKeepFirstOccurrence: Bool {
        let first = (0..<initial.count).map { position in position }.filter { position in
            (0..<position).allSatisfy { earlier in initial[earlier] != initial[position] }
        }.map { position in initial[position] }
        return pc == .admit || pc == .admitState
            || (admitted == initial.count && queue.filter { node in level[node - 1] == 1 } == first)
    }

    func queuePrecedes(_ lhs: Int, _ rhs: Int) -> Bool {
        (0..<queue.count).contains { position in
            queue[position] == rhs && (0..<position).contains { earlier in queue[earlier] == lhs }
        }
    }

    /// Among equal-length paths, the first predecessor in the queue wins; among repeated edges from that
    /// predecessor, the first edge wins. This describes the parent's order independently of the discovery step.
    @Invariant var parentsUseTheFirstOrderedEdge: Bool {
        (1..<stateCount + 1).allSatisfy { node in
            let source = parent[node - 1]
            return level[node - 1] <= 1 || ((offsets[source - 1]..<parentEdge[node - 1] - 1).allSatisfy { position in
                targets[position] != node
            } && (0..<queue.count).allSatisfy { position in
                let earlier = queue[position]
                return level[earlier - 1] != level[source - 1] || !queuePrecedes(earlier, source)
                    || (offsets[earlier - 1]..<offsets[earlier]).allSatisfy { edge in targets[edge] != node }
            })
        }
    }

    /// Equal-level queue entries are ordered by the queue position of their predecessors, then by edge order.
    @Invariant var queueKeepsFirstDiscoveryOrder: Bool {
        (1..<(1 < queue.count ? queue.count : 1)).allSatisfy { position in
            let lhs = queue[position - 1]
            let rhs = queue[position]
            let before = parent[lhs - 1]
            let after = parent[rhs - 1]
            return level[lhs - 1] != level[rhs - 1] || level[rhs - 1] == 1
                || (before == after ? parentEdge[lhs - 1] < parentEdge[rhs - 1] : queuePrecedes(before, after))
        }
    }

    /// When a goal is discovered at level greater than one, every earlier level has been fully expanded.
    @Invariant var foundGoalHasExpandedEarlierLevels: Bool {
        !found || level[goal - 1] == 1 || (head > 0 && level[current - 1] + 1 == level[goal - 1]
            && (0..<queue.count).allSatisfy { position in
                level[queue[position] - 1] >= level[current - 1] || position < head - 1
            })
    }

    // A visited state is an initial state at level one with nothing before it, or it is one
    // level after the state it was found from, by an edge of the graph that joins the two.
    @TLAName("levelIsOneMoreThanTheLevelOfTheStateFoundFrom") @Invariant var levelIsOneMoreThanParentsLevel: Bool {
        (0..<stateCount).allSatisfy { number in
            let nodeLevel = level[number]
            let previous = parent[number]
            let parentPosition = parentEdge[number]
            let unseen = nodeLevel == 0 && previous == 0 && parentPosition == 0
            let root = nodeLevel == 1 && previous == 0 && parentPosition == 0 && initial.contains((number + 1))
            let foundFromParent = nodeLevel > 1 && previous != 0 && nodeLevel == level[previous - 1] + 1
            let edgeLeavesParent = foundFromParent
                && parentPosition > offsets[previous - 1] && parentPosition <= offsets[previous]
            return unseen || root || (edgeLeavesParent && targets[parentPosition - 1] == (number + 1))
        }
    }

    // Every edge of a state taken from the queue before the current one leads to a visited
    // state no more than one level later. No shorter way to a state is left unread.
    @Invariant var expandedStatesHaveEverySuccessorVisited: Bool {
        (1..<(1 < head ? head : 1)).allSatisfy { position in
            (offsets[queue[position - 1] - 1]..<offsets[queue[position - 1]]).allSatisfy { edge in
                level[targets[edge] - 1] > 0
                    && level[targets[edge] - 1] <= level[queue[position - 1] - 1] + 1
            }
        }
    }

    // The same for the edges of the current state that have been dealt with.
    @TLAName("readEdgesOfTheCurrentStateLeadToVisitedStates") @Invariant var scannedEdgesLeadToVisitedStates: Bool {
        head == 0
            || (offsets[current - 1]..<edge).allSatisfy { edge in
                level[targets[edge] - 1] > 0
                    && level[targets[edge] - 1] <= level[current - 1] + 1
            }
    }

    @Invariant var foundMeansTheGoalIsVisited: Bool {
        found == (goal != 0 && level[goal - 1] > 0)
    }

    // A search that ends without its goal has visited every initial state, taken every visited
    // state from the queue and dealt with every edge of the last one, and every edge of a visited
    // state leads to a visited state. With the found-from states above, the visited states are
    // exactly the reachable states.
    @TLAName("finishedSearchWithoutTheGoalVisitedEveryReachableState") @Invariant var finishedSearchVisitedReachableStates: Bool {
        pc != .done || found || (
            (0..<initial.count).allSatisfy { position in
                level[initial[position] - 1] == 1
            }
            && head == queue.count
            && (head == 0 || edge == offsets[current])
            && (0..<stateCount).allSatisfy { number in
                level[number] == 0
                    || (offsets[number]..<offsets[(number + 1)])
                        .allSatisfy { edge in level[targets[edge] - 1] > 0 }
            }
        )
    }

    // Each written trace entry is a state at the entry's level, with the edge it was found by,
    // and the state it was found from is the entry before it. The last entry is the goal.
    @Invariant var traceFollowsTheStatesFoundFrom: Bool {
        traceEdges.count == trace.count
            && (trace.count == 0 || (found && trace.count == level[goal - 1]))
            && (0..<trace.count).allSatisfy { position in
                let traced = trace[position]
                let tracedEdge = traceEdges[position]
                let unwritten = traced == 0 && tracedEdge == 0
                let reached = traced > 0 && level[traced - 1] == (position + 1) && tracedEdge == parentEdge[traced - 1]
                return unwritten || (reached && ((position + 1) < trace.count || traced == goal)
                    && ((position + 1) == trace.count || parent[trace[(position + 1)] - 1] == traced))
            }
    }

    // The trace is written from the goal back: the entries after the walker's level are written,
    // the others are not, and the walker is the state the last written entry was found from.
    @Invariant var traceIsWrittenFromTheGoalBack: Bool {
        walker == 0
            || (level[walker - 1] > 0 && level[walker - 1] <= trace.count
                && (0..<trace.count).allSatisfy { position in
                    (trace[position] == 0) == ((position + 1) <= level[walker - 1])
                }
                && (level[walker - 1] == trace.count
                    || parent[trace[level[walker - 1]] - 1] == walker))
    }

    // A finished trace has every entry written, one for each level of the goal, and starts at an
    // initial state reached by no edge.
    @Invariant var finishedTraceReachesAnInitialState: Bool {
        pc != .done || (
            (!found && trace.count == 0)
                || (found && walker == 0 && trace.count == level[goal - 1]
                    && (0..<trace.count).allSatisfy { position in trace[position] > 0 }
                    && level[trace[0] - 1] == 1 && traceEdges[0] == 0)
        )
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension ShortestTraceSearch.Configuration {
    /// A step limit no run reaches. Reading the initial states takes at most two steps for each and one
    /// to leave the loop. Each state is taken once, discovered once and put in the trace once, and each of
    /// those returns to a step that selects the next one. Each edge is read once.
    package var stepBound: Int { 2 * initial.count + targets.count + 6 * stateCount + 8 }
}
