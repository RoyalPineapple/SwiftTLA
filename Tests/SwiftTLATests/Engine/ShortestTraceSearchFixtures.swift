import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAEngineModels

/// A directed graph as plain Swift keeps it: states are numbered from zero, and `successors[state]`
/// lists the targets of its edges in order. An edge may repeat and may lead to its own source.
struct SearchGraph: Sendable, CustomStringConvertible {
    var successors: [[Int]]
    var initial: [Int]

    var description: String { "successors \(successors), initial \(initial)" }

    /// The model's configuration for this graph: states numbered from one, edges in one array.
    func configuration(goal: Int?) -> SwiftTLAEngineModels.ShortestTraceSearch.Configuration {
        var offsets = [0]
        for targets in successors { offsets.append(offsets[offsets.count - 1] + targets.count) }
        return .init(stateCount: successors.count, offsets: offsets,
                     targets: successors.flatMap { $0.map { $0 + 1 } },
                     initial: initial.map { $0 + 1 }, goal: goal.map { $0 + 1 } ?? 0)
    }

    /// The graph on `count` states with an edge from `source` to `target` where bit `source * count + target`
    /// of `edges` is set, and the initial states whose bits of `initial` are set.
    init(count: Int, edges: Int, initial: Int) {
        successors = (0..<count).map { source in
            (0..<count).filter { target in edges & (1 << (source * count + target)) != 0 }
        }
        self.initial = (0..<count).filter { initial & (1 << $0) != 0 }
    }

    init(successors: [[Int]], initial: [Int]) {
        self.successors = successors
        self.initial = initial
    }

    /// Every graph on `count` states with no repeated edge, with every set of initial states.
    static func all(count: Int) -> [SearchGraph] {
        (0..<(1 << (count * count))).flatMap { edges in
            (0..<(1 << count)).map { initial in SearchGraph(count: count, edges: edges, initial: initial) }
        }
    }

    /// Minimum distances by repeated edge relaxation. Nil marks an unreachable state.
    func fewestEdges() -> [Int?] {
        var distance = [Int?](repeating: nil, count: successors.count)
        for state in initial { distance[state] = 0 }
        for _ in successors.indices {
            for (source, targets) in successors.enumerated() {
                guard let here = distance[source] else { continue }
                for target in targets where distance[target].map({ $0 > here + 1 }) ?? true {
                    distance[target] = here + 1
                }
            }
        }
        return distance
    }
}

/// `ShortestTraceSearch` with one defect: a discovered state gets the level of the state it was found
/// from, not one more. It is a copy of the model and differs from it in the first line of `discover` only.
@Fair
@TLAModel
struct LevelKeepingTraceSearch {
    enum Location: String, CaseIterable, Sendable {
        case admit, take, endSearch, finish, admitState, scan, discover, startTrace, walk, extendTrace
        case done = "Done"
    }

    let stateCount: Int
    /// One entry for each state and one more: the number of edges that leave earlier states.
    let offsets: [Int]
    let targets: [Int]
    let initial: [Int]
    /// The state to find a trace to, or zero to visit every reachable state.
    let goal: Int

    /// One for an initial state, one more than the level of the state it was found from for any
    /// other visited state, zero for a state not visited.
    private(set) var level: [Int]
    /// The state each state was found from. Zero for an initial state and for a state not visited.
    private(set) var parent: [Int]
    /// The position in `targets` of the edge each state was found by. Zero where `parent` is zero.
    private(set) var parentEdge: [Int]
    /// Visited states in the order of discovery.
    private(set) var queue: [Int] = []
    /// Initial states read so far. The one read last is `initial[admitted]`.
    private(set) var admitted: Int = 0
    /// States taken from the queue so far. The one taken last is `queue[head]`.
    private(set) var head: Int = 0
    /// The state taken last, `queue[head]`: its edges are being read. Zero before the first is taken.
    private(set) var current: Int = 0
    /// The position in `targets` of the last edge of `current` that has been dealt with.
    private(set) var edge: Int = 0
    /// The state being considered for a visit: the initial state read last, or the target of the edge
    /// after `edge`.
    private(set) var candidate: Int = 0
    /// The goal has a level.
    private(set) var found: Bool = false
    /// The next state to write into the trace, zero when there is none.
    private(set) var walker: Int = 0
    /// The trace from an initial state to the goal. Empty until the goal is found; then one entry for each
    /// level of the goal, zero until written.
    private(set) var trace: [Int] = []
    /// For each entry of `trace`, the position in `targets` of the edge that leads to it. Zero for the
    /// initial state and for an entry not yet written.
    private(set) var traceEdges: [Int] = []
    private(set) var pc: Location = .admit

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
        try require(pc == .admit)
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
        try require(pc == .take)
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
        try require(pc == .endSearch)
        if found {
            pc = .startTrace
        } else {
            pc = .finish
        }
    }

    @Action mutating func finish() throws {
        try require(pc == .finish)
        pc = .done
    }

    @Action mutating func admitState() throws {
        try require(pc == .admitState)
        level[candidate - 1] = 1
        queue.append(candidate)
        found = found || candidate == goal
        pc = .admit
    }

    @Action mutating func scan() throws {
        try require(pc == .scan)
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
        try require(pc == .discover)
        // The defect: one more than the level of `current` is right.
        level[candidate - 1] = level[current - 1]
        parent[candidate - 1] = current
        parentEdge[candidate - 1] = edge + 1
        queue.append(candidate)
        found = candidate == goal
        edge += 1
        pc = .scan
    }

    @Action mutating func startTrace() throws {
        try require(pc == .startTrace)
        trace = Array(repeating: 0, count: level[goal - 1])
        traceEdges = Array(repeating: 0, count: level[goal - 1])
        walker = goal
        pc = .walk
    }

    @Action mutating func walk() throws {
        try require(pc == .walk)
        if walker == 0 {
            pc = .finish
        } else {
            pc = .extendTrace
        }
    }

    @Action mutating func extendTrace() throws {
        try require(pc == .extendTrace)
        trace[level[walker - 1] - 1] = walker
        traceEdges[level[walker - 1] - 1] = parentEdge[walker - 1]
        walker = parent[walker - 1]
        pc = .walk
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try require(pc == .done)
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

/// A walk along a numbered graph given as compressed rows, as `ShortestTraceSearch` reads it: from state
/// `node`, action `followEdge1` follows edge `offsets[node] + 1`, `followEdge2` the edge after it, and so on, up to
/// four edges for each state. Explored by `ReachabilityGraph`, it gives a graph whose shortest traces
/// `ReachabilityGraph.trace(to:)` computes.
@TLAModel(.fixture)
enum EdgeListWalk {
    @_FixtureConfiguration struct Configuration: Sendable {
        let stateCount: Int
        let offsets: [Int]
        let targets: [Int]
    }

    @_FixtureState struct State {
        var node: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case followEdge1, followEdge2, followEdge3, followEdge4
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "EdgeListWalk") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, node: .oneOf(IntRange(1, through: config.stateCount)))
            Do(Action.followEdge1, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 1) {
                state.node.set(config.targets[config.offsets[state.node] + 1])
            }
            Do(Action.followEdge2, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 2) {
                state.node.set(config.targets[config.offsets[state.node] + 2])
            }
            Do(Action.followEdge3, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 3) {
                state.node.set(config.targets[config.offsets[state.node] + 3])
            }
            Do(Action.followEdge4, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 4) {
                state.node.set(config.targets[config.offsets[state.node] + 4])
            }
        }
    }
}
