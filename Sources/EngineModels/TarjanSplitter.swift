import SwiftTLA
import SwiftTLAMacros

/// Splits a set of states into groups that can each reach one another, with Tarjan's algorithm.
///
/// Out loud: take a request. Start a walk at each state not yet reached, in state order. Walk an
/// edge at a time. When a state has read all its edges and is the first of its group the walk
/// reached, its group is done. When every state has been reached, answer with the groups.
@TLAModel
struct TarjanSplitter {
    @Outputs enum Output: Hashable, Sendable {
        case split(into: [Set<Int>])
    }
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private(set) var asked = false
    private(set) var nodes: Set<Int> = []
    /// Per state, the order the walk reached it in, counted over every request; reached in this request when above
    /// `base`. A request never clears the tables, so it costs the states it asks about, not every state.
    private(set) var index: [Int] = []
    private(set) var lowlink: [Int] = []
    /// Per state, the next edge it will read.
    private(set) var next: [Int] = []
    /// Per state, its slot on the stack when the walk reached it.
    private(set) var slot: [Int] = []
    private(set) var reached = 0
    /// `reached` when the request came.
    private(set) var base = 0
    /// The request's states in state order, and how many of them a walk has been tried from.
    private(set) var order: [Int] = []
    private(set) var tried = 0
    /// The states of groups not yet done, in the order they were reached, are the first `height` of `stack`; the
    /// slots above are left over and get written again.
    private(set) var stack: [Int] = []
    private(set) var height = 0
    /// The walk from its start to the state it is at.
    private(set) var path: [Int] = []
    private(set) var groups: [Set<Int>] = []

    /// Asks for the groups of `nodes` in `graph`; edges to states outside `nodes` are not walked. Only the holder
    /// asks, one request at a time; a new request starts over, so it never refuses. The tables are kept while the
    /// graph is the same.
    @Action mutating func split(graph: StateGraph, _ nodes: Set<Int>) {
        if graph != self.graph {
            self.graph = graph
            index = []
            reached = 0
        }
        asked = true
        self.nodes = nodes
        if index.count != nodeCount {
            index = (0..<nodeCount).map { _ in 0 }
            lowlink = (0..<nodeCount).map { _ in 0 }
            next = (0..<nodeCount).map { _ in 0 }
            slot = (0..<nodeCount).map { _ in 0 }
        }
        base = reached
        order = (1..<nodeCount + 1).filter { state in nodes.contains(state) }
        tried = 0
        height = 0
        path = []
        groups = []
    }

    @Process private static func run() async throws {
        while true {
            try await takeRequest()
            while try await startWalk() {
                while try await walk() {}
            }
            try await answer()
        }
    }

    @Step private mutating func takeRequest() throws {
        try #when(asked)
    }

    /// Tries the next state of the request, in state order: a walk starts there unless an earlier walk reached it.
    /// Returns false when every state has been tried.
    @Step private mutating func startWalk() -> Bool {
        if tried == order.count { return false }
        let state = order[tried]
        tried += 1
        if index[state - 1] <= base { reach(state) }
        return true
    }

    /// One move of the walk. Returns whether the walk goes on.
    @Step private mutating func walk() -> Bool {
        if path.isEmpty { return false }
        let state = path[path.count - 1]
        if next[state - 1] < offsets[state] {
            let target = targets[next[state - 1]]
            next[state - 1] += 1
            if nodes.contains(target) && index[target - 1] <= base {
                reach(target)
            } else if isOnStack(target) && index[target - 1] < lowlink[state - 1] {
                lowlink[state - 1] = index[target - 1]
            }
        } else {
            if lowlink[state - 1] == index[state - 1] {
                let at = slot[state - 1]
                groups.append(Set((at..<height).map { place in stack[place] }))
                height = at
            }
            path.removeLast()
            if !path.isEmpty && lowlink[state - 1] < lowlink[path[path.count - 1] - 1] {
                lowlink[path[path.count - 1] - 1] = lowlink[state - 1]
            }
        }
        return !path.isEmpty
    }

    var nodeCount: Int { graph.count }
    var offsets: [Int] { graph.offsets }
    var targets: [Int] { graph.targets }

    @Step private mutating func answer() {
        asked = false
        outputs.split(into: groups)
    }

    private mutating func reach(_ state: Int) {
        reached += 1
        index[state - 1] = reached
        lowlink[state - 1] = reached
        next[state - 1] = offsets[state - 1]
        slot[state - 1] = height
        if height == stack.count {
            stack.append(state)
        } else {
            stack[height] = state
        }
        height += 1
        path.append(state)
    }

    /// Whether `state` is on the stack: reached in this request, and its slot still holds it.
    func isOnStack(_ state: Int) -> Bool {
        index[state - 1] > base && slot[state - 1] < height && stack[slot[state - 1]] == state
    }

    /// The states of the request that `seen` reaches, by at most `rounds` edges.
    func reachable(from seen: Set<Int>, rounds: Int) -> Set<Int> {
        let wider = Set((1..<nodeCount + 1).filter { state in
            nodes.contains(state) && (seen.contains(state) || seen.contains { source in
                (offsets[source - 1]..<offsets[source]).contains { edge in targets[edge] == state }
            })
        })
        return rounds == 0 ? seen : reachable(from: wider, rounds: rounds - 1)
    }

    /// The states of the request that reach `state` and that `state` reaches: its strongly connected component.
    func component(of state: Int) -> Set<Int> {
        let ahead = reachable(from: Set([state]), rounds: nodeCount)
        return Set(ahead.filter { other in reachable(from: Set([other]), rounds: nodeCount).contains(state) })
    }

    /// Every state on the stack has been reached and is in no finished group.
    @Invariant var stackHoldsOpenStates: Bool {
        (0..<height).allSatisfy { place in
            index[stack[place] - 1] > base && !groups.contains { group in group.contains(stack[place]) }
        }
    }

    /// Each finished group is exactly the strongly connected component of each of its states. This is the
    /// definition, checked by reachability, independent of how the walk found the group.
    @Invariant var groupsAreComponents: Bool {
        groups.allSatisfy { group in group.allSatisfy { state in component(of: state) == group } }
    }

    /// The open walk is in the order the walk reached its states.
    @Invariant var pathIsInDiscoveryOrder: Bool {
        (0..<path.count).allSatisfy { at in at == 0 || index[path[at - 1] - 1] < index[path[at] - 1] }
    }

    /// When the splitter is waiting for a request, its last answer covers the last request, each state once.
    @Invariant var answerCoversTheRequest: Bool {
        asked || (Set((1..<nodeCount + 1).filter { state in groups.contains { group in group.contains(state) } }) == nodes
            && groups.reduce(0) { total, group in total + group.count } == nodes.count)
    }
}
