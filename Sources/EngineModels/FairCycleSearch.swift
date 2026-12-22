import SwiftTLA
import SwiftTLAMacros

/// Find the shortest fair closed walk through one chosen state, breaking ties by state order and then action order.
///
/// ## Why search configurations instead of states?
///
/// A liveness counterexample ends with a repeatable closed walk. The walk must meet any fairness conditions the author selected. A two-edge walk back to its starting state may be too short because it fails to take a continuously enabled action. Another walk through that same state may be fair. Searching only the states would lose that distinction.
///
/// This model searches configurations that include the current state and the facts needed to decide whether the walk is fair. A closed walk can revisit states and edges. The returned cycle is this kind of walk.
///
/// ## Input and result
///
/// The configuration fixes the graph. The caller numbers the allowed states from 1 in state order, includes only the allowed internal edges, and adds a stutter edge for each node. A stutter edge leaves the state unchanged. Edges leaving node `n` occupy `offsets[n - 1]..<offsets[n]` in the Swift array `targets`. Edge ID `e` starts at 1. `ranks[e - 1]` records the action order. Equal actions have equal ranks, and stuttering ranks after every action.
///
/// There are `conditionCount` fairness conditions. For a zero-based condition index `c`, `strong[c]` identifies strong fairness. `takes[(e - 1) * conditionCount + c]` says whether edge `e` takes the action. `enabled[(n - 1) * conditionCount + c]` says whether that action is enabled in node `n`.
///
/// A fair repeating walk must take each weakly fair action or visit a state where it is disabled. For strong fairness it must take the action or never encounter a state where it is enabled. If the caller marks any node as `required`, the walk must visit at least one of those nodes.
///
/// On success, `found` is true. `cycle` holds the state IDs from `root` back to `root`, and `cycleEdges` holds the corresponding edge IDs, each one being a position in the flat target list numbered from 1. On failure, `found` is false.
///
/// ## How the search works
///
/// The configuration records the current `node`, whether the walk has encountered a required state (`visited`), and its `status` for every fairness condition. A weak condition has two statuses, pending (0) or satisfied (1). A strong condition has three: enabled nowhere and never taken (0), enabled at least once but never taken (1), and taken (2).
///
/// The search uses breadth-first search, which visits short walks before longer ones. Two walks reaching the same configuration have identical possible continuations. The model keeps the shortest known walk to each configuration, using the earlier walk in state and action order to resolve equal lengths. Configurations are numbered as they are found and those numbers form the search queue.
///
/// An edge returning to `root` completes a cycle if the resulting configuration meets the fairness and required-state conditions. The search finishes the current level before selecting the earliest completion. The final steps reconstruct its state and edge lists.
///
/// The invariants check configuration uniqueness, the changes in fairness status along each edge, and that expanded edges are accounted for. A finished witness is a fair closed walk through the root, and the kept completion is shortest. A failure result excludes a fair completion in the supplied search graph. The winning level must have been expanded before the result is chosen. `terminates` checks that the configuration search ends: the process is weakly fair, so its steps keep running, and there are finitely many configurations, each taken and expanded at most once.
///
/// The steps of `LivenessChecker.makeCycle` (LivenessChecker.swift) and where each one is here:
///
/// | Statement of `makeCycle`                                              | Here |
/// |-----------------------------------------------------------------------|------|
/// | `CycleSearchConfiguration(state:visitedRequiredState:takenActions:disabledActions:enabledActions:)` | a configuration: `node`, `visited`, `status`. The three sets are folded into one status per condition, which is all that `isFair` reads |
/// | `let initial = advance(.initial(at: root), state: root, edge: nil)`   | `start`: configuration one, `initialStatus` |
/// | `while !frontier.isEmpty`, `for (configuration, path) in frontier`    | `take`: `head += 1` through the queue, one level after another |
/// | `for edge in edges(from:) where component.contains(edge.target) && allowsEdge(edge)` | `scan`: the edges of the node, which the caller already restricted |
/// | `advance(configuration, state: edge.target, edge: edge)`              | `scan`: `nextStatus`, `nextVisited` |
/// | `if nextConfiguration.state == root, isFair(nextConfiguration)`       | `scan` keeps it as a completion |
/// | `completed.append(nextPath)`, `completed.min(by: cyclePathOrder)`     | `scan`: keeps the completion that `precedes` the kept one |
/// | `guard let previous = seen[nextConfiguration] else { seen[...] = nextPath }` | `scan`: a new configuration is appended to the queue |
/// | `if nextPath.actions.count == previous.actions.count, cyclePathOrder(nextPath, previous)` | `scan`: a configuration found again on the same level takes the earlier way |
/// | `if let shortest = completed.min(...) { return ... }`                 | `take`: a completion ends the search after its level; `startCycle` sets `found`, `extendCycle` writes the walk out |
/// | `return nil`                                                          | `take` with the queue read and no completion; `startCycle` leaves `found` false |
@TLAModel
package struct FairCycleSearch {
    package let nodeCount: Int
    /// One entry for each node and one more: the number of edges that leave earlier nodes.
    package let offsets: [Int]
    package let targets: [Int]
    /// For each edge, the place of its action in action order. The stutter edge ranks last.
    package let ranks: [Int]
    package let conditionCount: Int
    package let strong: [Bool]
    /// For each edge and condition, `(edge - 1) * conditionCount + condition - 1`: the edge takes the action.
    package let takes: [Bool]
    /// For each node and condition, `(node - 1) * conditionCount + condition - 1`: the action is enabled.
    package let enabled: [Bool]
    /// For each node: a fair cycle must visit one of the nodes marked here, when any is.
    package let required: [Bool]
    package let root: Int

    /// For each configuration found, in the order found: its node.
    private(set) package var node: [Int] = []
    /// For each configuration: the walk to it has visited a required node.
    private(set) package var visited: [Bool] = []
    /// For each configuration and condition, `(configuration - 1) * conditionCount + condition - 1`: its status.
    private(set) package var status: [Int] = []
    /// For each configuration: the number of nodes on the walk to it. The first configuration is on level one.
    private(set) package var level: [Int] = []
    /// For each configuration: the configuration it was found from, zero for the first.
    private(set) package var parent: [Int] = []
    /// For each configuration: the edge it was found by, zero for the first.
    private(set) package var parentEdge: [Int] = []
    /// Each configuration found, by its `key`.
    private(set) package var numbered: [[Int]: Int] = [:]
    /// Configurations taken from the queue so far. The one taken last is `current`.
    private(set) package var head: Int = 0
    private(set) package var current: Int = 0
    /// The position in `targets` of the last edge of `current`'s node that has been dealt with.
    private(set) package var edge: Int = 0
    /// The configuration and edge of the kept completion; zero when there is none.
    private(set) package var bestParent: Int = 0
    private(set) package var bestEdge: Int = 0
    private(set) package var found: Bool = false
    /// The next configuration to write into the cycle, zero when there is none.
    private(set) package var walker: Int = 0
    private(set) package var cycle: [Int] = []
    private(set) package var cycleEdges: [Int] = []

    init(nodeCount: Int, offsets: [Int], targets: [Int], ranks: [Int], conditionCount: Int, strong: [Bool],
         takes: [Bool], enabled: [Bool], required: [Bool], root: Int) {
        self.nodeCount = nodeCount
        self.offsets = offsets
        self.targets = targets
        self.ranks = ranks
        self.conditionCount = conditionCount
        self.strong = strong
        self.takes = takes
        self.enabled = enabled
        self.required = required
        self.root = root
    }

    @Assumption var validConfiguration: Bool {
        let hasOffsetShape = nodeCount >= 1 && offsets.count == nodeCount + 1
            && offsets[0] == 0 && offsets[nodeCount] == targets.count
        let hasOrderedOffsets = hasOffsetShape && (0..<nodeCount).allSatisfy { number in
            offsets[number] <= offsets[number + 1]
        }
        let hasValidTargets = hasOrderedOffsets && (0..<targets.count).allSatisfy { slot in
            targets[slot] >= 1 && targets[slot] <= nodeCount
        }
        return hasValidTargets && ranks.count == targets.count && ranks.allSatisfy { rank in rank > 0 }
            && conditionCount >= 0 && strong.count == conditionCount
            && takes.count == targets.count * conditionCount
            && enabled.count == nodeCount * conditionCount
            && required.count == nodeCount
            && root >= 1 && root <= nodeCount
    }

    /// Whether some node is required.
    var needsRequired: Bool { required.contains(true) }

    /// The status of condition `condition` (from one) at the start, in `root`.
    func initialStatus(_ condition: Int) -> Int {
        let isEnabled = enabled[(root - 1) * conditionCount + condition - 1]
        return strong[condition - 1] ? (isEnabled ? 1 : 0) : (isEnabled ? 0 : 1)
    }

    /// The status of condition `condition` after `from`, a configuration, takes the edge at position `through`.
    func advancedStatus(_ condition: Int, from: Int, through: Int) -> Int {
        let before = status[(from - 1) * conditionCount + condition - 1]
        let taken = takes[(through - 1) * conditionCount + condition - 1]
        let isEnabled = enabled[(targets[through - 1] - 1) * conditionCount + condition - 1]
        return strong[condition - 1]
            ? (before == 2 || taken ? 2 : (before == 1 || isEnabled ? 1 : 0))
            : (before == 1 || taken || !isEnabled ? 1 : 0)
    }

    /// Whether a configuration with these statuses, which has or has not visited a required node, is fair.
    func isFair(_ statuses: [Int], hasVisited: Bool) -> Bool {
        (hasVisited || !needsRequired) && (0..<conditionCount).allSatisfy { condition in
            strong[condition] ? statuses[condition] != 1 : statuses[condition] == 1
        }
    }

    /// The full configuration is its key; no fixed-width integer has to encode the number of fairness conditions.
    func key(at place: Int, hasVisited: Bool, statuses: [Int]) -> [Int] {
        [place, hasVisited ? 1 : 0] + statuses
    }

    /// The statuses of configuration `configuration`.
    func statuses(of configuration: Int) -> [Int] {
        (0..<conditionCount).map { condition in status[(configuration - 1) * conditionCount + condition] }
    }

    /// Two walks compared from their ends back: the configurations still to compare, which are on the same level, and
    /// the earliest difference seen so far in their nodes and in their actions. A difference is negative when the left
    /// walk comes first, and zero when none has been seen.
    struct Comparison: Hashable, Sendable {
        let lhs: Int
        let rhs: Int
        let nodes: Int
        let actions: Int
    }

    /// Compares the last node and action of the two walks and moves both back one level.
    func steppedBack(_ walks: Comparison) -> Comparison {
        let nodes = node[walks.lhs - 1] - node[walks.rhs - 1]
        let actions = ranks[parentEdge[walks.lhs - 1] - 1] - ranks[parentEdge[walks.rhs - 1] - 1]
        return Comparison(lhs: parent[walks.lhs - 1], rhs: parent[walks.rhs - 1],
                          nodes: nodes == 0 ? walks.nodes : nodes, actions: actions == 0 ? walks.actions : actions)
    }

    /// Moves both walks back one level for each number in `from..<to`, or until they meet: from there to the root they
    /// are the same walk. Splits the range so the call stack grows only logarithmically with the length of the walks.
    func compared(_ walks: Comparison, from: Int, to: Int) -> Comparison {
        let middle = from + (to - from) / 2
        let half = from + 1 < to && walks.lhs != walks.rhs ? compared(walks, from: from, to: middle) : walks
        return from == to || walks.lhs == walks.rhs ? walks
            : (from + 1 == to ? steppedBack(walks) : compared(half, from: middle, to: to))
    }

    /// Whether the walk to `lhs` and then the edge `lhsEdge` comes before the walk to `rhs` and then `rhsEdge`. The two
    /// configurations are on the same level and the two edges lead to the same node: nodes first, then actions.
    func precedes(_ lhs: Int, _ lhsEdge: Int, _ rhs: Int, _ rhsEdge: Int) -> Bool {
        let walks = compared(Comparison(lhs: lhs, rhs: rhs, nodes: 0, actions: 0), from: 1, to: level[lhs - 1])
        return walks.nodes != 0 ? walks.nodes < 0
            : (walks.actions != 0 ? walks.actions < 0 : ranks[lhsEdge - 1] < ranks[rhsEdge - 1])
    }

    /// The statuses after configuration `from` takes the edge at position `through`.
    func statusesAfter(_ from: Int, through: Int) -> [Int] {
        (1..<conditionCount + 1).map { condition in advancedStatus(condition, from: from, through: through) }
    }

    /// Whether the edge at position `through` completes a fair cycle from configuration `from`.
    func completes(_ from: Int, through: Int) -> Bool {
        targets[through - 1] == root
            && isFair(statusesAfter(from, through: through), hasVisited: visited[from - 1] || required[root - 1])
    }

    /// Whether every edge of configuration `configuration` has been dealt with.
    func isExpanded(_ configuration: Int) -> Bool {
        configuration < head || (configuration == head && position != .scan)
    }

    /// Number the root's configuration, expand the queue one configuration at a time until it is read or the level
    /// of a kept completion is done, then write the kept completion's walk out.
    @Process private static func run() async throws {
        try await start()
        while try await take() {
            while try await scan() {}
        }
        if try await startCycle() {
            while try await extendCycle() {}
        }
    }

    /// Numbers the configuration of the root before any edge: configuration one.
    @Step private mutating func start() {
        let first = (1..<conditionCount + 1).map { condition in initialStatus(condition) }
        let hasVisited = required[root - 1]
        node = [root]
        visited = [hasVisited]
        status = first
        level = [1]
        parent = [0]
        parentEdge = [0]
        numbered = [key(at: root, hasVisited: hasVisited, statuses: first): 1]
    }

    /// Takes the next configuration from the queue to read its node's edges. False when the queue is read, or when
    /// a completion is kept and its level is done.
    @Step private mutating func take() -> Bool {
        if head == node.count || (bestParent != 0 && level[head] != level[bestParent - 1]) {
            return false
        }
        head += 1
        current = head
        edge = offsets[node[current - 1] - 1]
        return true
    }

    /// Reads the next edge of `current`'s node. An edge that closes a fair cycle at the root is a completion, kept
    /// when it comes before the kept one; any other edge leads to a configuration, numbered if it is new and given
    /// the earlier way to it if it is on the next level. False when every edge is read.
    @Step private mutating func scan() -> Bool {
        if edge == offsets[node[current - 1]] {
            return false
        }
        let target = targets[edge]
        let nextStatus = (1..<conditionCount + 1).map { condition in
            advancedStatus(condition, from: current, through: edge + 1)
        }
        let nextVisited = visited[current - 1] || required[target - 1]
        let previous = numbered[key(at: target, hasVisited: nextVisited, statuses: nextStatus), default: 0]
        if target == root && isFair(nextStatus, hasVisited: nextVisited) {
            if bestParent == 0 || precedes(current, edge + 1, bestParent, bestEdge) {
                bestParent = current
                bestEdge = edge + 1
            }
        } else if previous == 0 {
            numbered[key(at: target, hasVisited: nextVisited, statuses: nextStatus)] = node.count + 1
            node.append(target)
            visited.append(nextVisited)
            status.append(contentsOf: nextStatus)
            level.append(level[current - 1] + 1)
            parent.append(current)
            parentEdge.append(edge + 1)
        } else if level[previous - 1] == level[current - 1] + 1
                    && precedes(current, edge + 1, parent[previous - 1], parentEdge[previous - 1]) {
            parent[previous - 1] = current
            parentEdge[previous - 1] = edge + 1
        }
        edge += 1
        return true
    }

    /// Makes room for the kept completion's walk and starts it at the configuration the completion leaves from. False
    /// when no completion was kept.
    @Step private mutating func startCycle() -> Bool {
        if bestParent == 0 {
            return false
        }
        found = true
        cycle = Array(repeating: 0, count: level[bestParent - 1] + 1)
        cycleEdges = Array(repeating: 0, count: level[bestParent - 1])
        cycle[level[bestParent - 1]] = root
        cycleEdges[level[bestParent - 1] - 1] = bestEdge
        walker = bestParent
        return true
    }

    /// Writes `walker`'s node, and the edge it was found by, at its level, and moves to the configuration it was
    /// found from. False after the first configuration.
    @Step private mutating func extendCycle() -> Bool {
        cycle[level[walker - 1] - 1] = node[walker - 1]
        if level[walker - 1] > 1 {
            cycleEdges[level[walker - 1] - 2] = parentEdge[walker - 1]
        }
        walker = parent[walker - 1]
        return walker != 0
    }

    // Each configuration is numbered once, by its key, and the tables have one entry for each.
    @Invariant var configurationsAreNumberedOnce: Bool {
        visited.count == node.count && level.count == node.count
            && parent.count == node.count && parentEdge.count == node.count
            && status.count == node.count * conditionCount
            && numbered.keys.count == node.count
            && (1..<node.count + 1).allSatisfy { configuration in
                numbered[key(at: node[configuration - 1], hasVisited: visited[configuration - 1],
                             statuses: statuses(of: configuration)), default: 0] == configuration
            }
    }

    // The initial configuration records the root's required mark and each condition's enabledness before any edge.
    @Invariant var startsWithTheRootConfiguration: Bool {
        position == .start ? node.isEmpty : !node.isEmpty && node[0] == root && visited[0] == required[root - 1]
            && (0..<conditionCount).allSatisfy { condition in
                let present = enabled[(root - 1) * conditionCount + condition]
                return status[condition] == (strong[condition] == present ? 1 : 0)
            }
    }

    @Invariant var queueCursorsAreValid: Bool {
        head >= 0 && head <= node.count && current == head
            && (head == 0 || (edge >= offsets[node[current - 1] - 1] && edge <= offsets[node[current - 1]]))
    }

    // A configuration other than the first is one level after the one it was found from, by an edge of that one's
    // node to its own node, and its visit mark and statuses are what that edge makes of the earlier ones.
    @Invariant var configurationsFollowTheirEdge: Bool {
        (1..<node.count + 1).allSatisfy { configuration in
            let previous = parent[configuration - 1]
            let through = parentEdge[configuration - 1]
            let isFirst = configuration == 1 && previous == 0 && through == 0 && level[0] == 1 && node[0] == root
            return isFirst || configuration > 1 && previous >= 1 && previous < configuration
                && level[configuration - 1] == level[previous - 1] + 1
                && through > offsets[node[previous - 1] - 1] && through <= offsets[node[previous - 1]]
                && targets[through - 1] == node[configuration - 1]
                && visited[configuration - 1] == (visited[previous - 1] || required[node[configuration - 1] - 1])
                && (1..<conditionCount + 1).allSatisfy { condition in
                    status[(configuration - 1) * conditionCount + condition - 1]
                        == advancedStatus(condition, from: previous, through: through)
                }
        }
    }

    // Breadth-first order: levels never fall along the queue.
    @Invariant var queueIsInLevelOrder: Bool {
        (1..<(1 < node.count ? node.count : 1)).allSatisfy { slot in
            level[slot - 1] <= level[slot]
        }
    }

    // A kept completion is an edge to the root from a configuration taken from the queue, and it makes that
    // configuration fair.
    @Invariant var keptCompletionIsFair: Bool {
        bestParent == 0 || (
            bestParent <= head
                && bestEdge > offsets[node[bestParent - 1] - 1] && bestEdge <= offsets[node[bestParent - 1]]
                && targets[bestEdge - 1] == root
                && isFair((1..<conditionCount + 1).map { condition in
                    advancedStatus(condition, from: bestParent, through: bestEdge)
                }, hasVisited: visited[bestParent - 1] || required[root - 1])
        )
    }

    // A finished cycle starts and ends at the root, each edge leaves the node before it and leads to the node after
    // it, and the cycle is fair: it is the walk to the kept completion and the completing edge.
    @Invariant var finishedCycleIsAFairClosedWalk: Bool {
        position != .finished || !found || (
            walker == 0 && cycle.count == cycleEdges.count + 1 && cycle.count >= 2
                && cycle[0] == root && cycle[cycle.count - 1] == root
                && (0..<cycleEdges.count).allSatisfy { slot in
                    cycleEdges[slot] > offsets[cycle[slot] - 1]
                        && cycleEdges[slot] <= offsets[cycle[slot]]
                        && targets[cycleEdges[slot] - 1] == cycle[slot + 1]
                }
        )
    }

    /// The node and action sequences of a path, read directly from the predecessor chain for the claims below.
    func pathNodes(_ configuration: Int) -> [Int] {
        configuration == 0 ? [] : pathNodes(parent[configuration - 1]) + [node[configuration - 1]]
    }

    func pathEdges(_ configuration: Int) -> [Int] {
        configuration <= 1 ? [] : pathEdges(parent[configuration - 1]) + [parentEdge[configuration - 1]]
    }

    func pathRanks(_ configuration: Int) -> [Int] {
        pathEdges(configuration).map { slot in ranks[slot - 1] }
    }

    /// Compares the concrete equal-length walks to the same target, independently of `precedes` and its recursive
    /// three-way comparators. A walk is no later when identical or smaller at the first differing node or rank.
    func pathNoLater(_ lhs: Int, _ lhsEdge: Int, than rhs: Int, _ rhsEdge: Int) -> Bool {
        let left: [Int] = pathNodes(lhs) + [targets[lhsEdge - 1]] + pathRanks(lhs) + [ranks[lhsEdge - 1]]
        let right: [Int] = pathNodes(rhs) + [targets[rhsEdge - 1]] + pathRanks(rhs) + [ranks[rhsEdge - 1]]
        return left == right || (0..<level[lhs - 1] * 2 + 1).contains { slot in
            left[slot] < right[slot] && (0..<slot).allSatisfy { earlier in left[earlier] == right[earlier] }
        }
    }

    /// For an expanded edge that completes a cycle, the kept completion is shorter or no later at the same length.
    func keepsBestCompletion(_ configuration: Int, through: Int) -> Bool {
        bestParent != 0 && (level[bestParent - 1] < level[configuration - 1]
            || (level[bestParent - 1] == level[configuration - 1]
                && pathNoLater(bestParent, bestEdge, than: configuration, through)))
    }

    /// For an expanded edge that does not complete a cycle, its successor has a shorter or equal-length, no-later
    /// path. Every edge leaving a level has been dealt with before the queue expands the next level.
    func keepsBestPath(_ configuration: Int, through: Int, reached: [Int]) -> Bool {
        let successor = numbered[reached, default: 0]
        return successor != 0 && (level[successor - 1] < level[configuration - 1] + 1
            || (level[successor - 1] == level[configuration - 1] + 1
                && pathNoLater(parent[successor - 1], parentEdge[successor - 1], than: configuration, through)))
    }

    // Breadth-first completeness and optimality: every edge of an expanded configuration is accounted for, and
    // neither a shorter nor a lexicographically earlier equal-length path or completion has been thrown away.
    @Invariant var expandedEdgesAreAccountedFor: Bool {
        (1..<node.count + 1).allSatisfy { configuration in
            !isExpanded(configuration)
                || (offsets[node[configuration - 1] - 1]..<offsets[node[configuration - 1]]).allSatisfy { slot in
                    let after = statusesAfter(configuration, through: slot + 1)
                    let reached = key(at: targets[slot],
                                      hasVisited: visited[configuration - 1] || required[targets[slot] - 1],
                                      statuses: after)
                    return completes(configuration, through: slot + 1)
                        ? keepsBestCompletion(configuration, through: slot + 1)
                        : keepsBestPath(configuration, through: slot + 1, reached: reached)
                }
        }
    }

    // The kept completion is the shortest: no configuration on an earlier level has an edge that completes a cycle.
    @Invariant var keptCompletionIsShortest: Bool {
        bestParent == 0 || (1..<node.count + 1).allSatisfy { configuration in
            level[configuration - 1] >= level[bestParent - 1]
                || (offsets[node[configuration - 1] - 1]..<offsets[node[configuration - 1]]).allSatisfy { slot in
                    !completes(configuration, through: slot + 1)
                }
        }
    }

    // A search that finds nothing has expanded every configuration it reached, and none has an edge that completes a
    // cycle: with the invariant above, no fair cycle through the root exists.
    @Invariant var notFoundMeansNoFairCycle: Bool {
        position != .finished || found || (head == node.count && bestParent == 0)
    }

    // A found cycle has considered every configuration at or below its finishing level. Combined with edge
    // completeness and the root claim, all shorter and equal-length competing paths have been represented.
    @Invariant var foundExpandedTheWinningLevel: Bool {
        position != .finished || !found || (bestParent != 0 && (1..<node.count + 1).allSatisfy { configuration in
            level[configuration - 1] > level[bestParent - 1] || isExpanded(configuration)
        })
    }

    // The returned arrays are exactly the winning predecessor chain and completion edge, not merely a fair walk.
    @Invariant var finishedCycleIsTheKeptCompletion: Bool {
        position != .finished || !found || (bestParent != 0
            && cycle == pathNodes(bestParent) + [root]
            && cycleEdges.count == level[bestParent - 1]
            && cycleEdges == pathEdges(bestParent) + [bestEdge])
    }

    /// Independently reconstruct the condition status of each numbered configuration from its actual walk. The
    /// transition's status update is not used as the specification of its own result.
    @Invariant var configurationsDescribeTheirWalks: Bool {
        (1..<node.count + 1).allSatisfy { configuration in
            let nodes = pathNodes(configuration)
            let edges = pathEdges(configuration)
            return visited[configuration - 1] == nodes.contains { place in required[place - 1] }
                && (0..<conditionCount).allSatisfy { condition in
                    let taken = edges.contains { slot in takes[(slot - 1) * conditionCount + condition] }
                    let enabledSomewhere = nodes.contains { place in enabled[(place - 1) * conditionCount + condition] }
                    let disabledSomewhere = nodes.contains { place in !enabled[(place - 1) * conditionCount + condition] }
                    let expected = strong[condition] ? (taken ? 2 : (enabledSomewhere ? 1 : 0))
                        : (taken || disabledSomewhere ? 1 : 0)
                    return status[(configuration - 1) * conditionCount + condition] == expected
                }
        }
    }

    /// Fairness read off the walk itself: it visits a required node when one is required, and each condition is
    /// taken on it, or for a weak one disabled at some node of it, or for a strong one enabled at none.
    func walkIsFair(nodes: [Int], edges: [Int]) -> Bool {
        let visitsRequired = !needsRequired || nodes.contains { place in required[place - 1] }
        return visitsRequired && (0..<conditionCount).allSatisfy { condition in
            let taken = edges.contains { slot in takes[(slot - 1) * conditionCount + condition] }
            let enabledSomewhere = nodes.contains { place in enabled[(place - 1) * conditionCount + condition] }
            let disabledSomewhere = nodes.contains { place in !enabled[(place - 1) * conditionCount + condition] }
            return taken || (strong[condition] ? !enabledSomewhere : disabledSomewhere)
        }
    }

    /// A rejected edge back to the root cannot be a fair closed walk. This binds the search's coverage proof to the
    /// fairness definition, even when it reports that no fair cycle exists.
    @Invariant var completionsMatchFairnessDefinition: Bool {
        (1..<node.count + 1).allSatisfy { configuration in
            (offsets[node[configuration - 1] - 1]..<offsets[node[configuration - 1]]).allSatisfy { slot in
                completes(configuration, through: slot + 1)
                    == (targets[slot] == root && walkIsFair(nodes: pathNodes(configuration) + [root],
                        edges: pathEdges(configuration) + [slot + 1]))
            }
        }
    }

    @Invariant var finishedCycleIsFairByDefinition: Bool {
        position != .finished || !found || walkIsFair(nodes: cycle, edges: cycleEdges)
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension FairCycleSearch.Configuration {
    /// A step limit no run reaches. There are at most `nodeCount * 2 * 3^conditionCount` configurations. Each is taken
    /// once, each edge of its node takes one step and leaving its node one; writing the cycle takes one step for each
    /// configuration on it. The count saturates at `Int.max` instead of overflowing.
    package var stepBound: Int {
        func times(_ lhs: Int, _ rhs: Int) -> Int {
            let (product, overflow) = lhs.multipliedReportingOverflow(by: rhs)
            return overflow ? Int.max : product
        }
        let configurations = (0..<conditionCount).reduce(times(nodeCount, 2)) { count, _ in times(count, 3) }
        let steps = times(configurations, 2 * targets.count + 4)
        return steps > Int.max - 8 ? Int.max : steps + 8
    }
}
