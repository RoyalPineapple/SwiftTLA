import SwiftTLA
import SwiftTLAMacros

/// Splits a set of states into groups that can each reach one another, with Tarjan's algorithm.
///
/// Out loud: take a request. Start a walk at each state not yet reached, in state order. Walk an
/// edge at a time. When a state has read all its edges and is the first of its group the walk
/// reached, its group is done. When every state has been reached, answer with the groups.
@TLAModel(outputs: TarjanSplitterOutput.self)
struct TarjanSplitter {
    let nodeCount: Int
    let offsets: [Int]
    let targets: [Int]

    var everySet: Set<Set<Int>> { Set<Int>.all(subsetsOf: 1..<nodeCount + 1) }

    init(nodeCount: Int, offsets: [Int], targets: [Int]) {
        self.nodeCount = nodeCount
        self.offsets = offsets
        self.targets = targets
    }

    private(set) var asked = false
    private(set) var nodes: Set<Int> = []
    /// Per state, 0 until the walk reaches it, then the order it was reached in.
    private(set) var index: [Int] = []
    private(set) var lowlink: [Int] = []
    /// Per state, the next edge it will read.
    private(set) var next: [Int] = []
    private(set) var reached = 0
    /// The states of groups not yet done, in the order they were reached.
    private(set) var stack: [Int] = []
    /// The walk from its start to the state it is at.
    private(set) var path: [Int] = []
    private(set) var groups: [Set<Int>] = []

    /// Asks for the groups of `nodes`. One request at a time: the next waits for the answer.
    @Action mutating func split(@In(\Self.everySet) _ nodes: Set<Int>) throws {
        try #when(!asked)
        asked = true
        self.nodes = nodes
        index = (0..<nodeCount).map { _ in 0 }
        lowlink = (0..<nodeCount).map { _ in 0 }
        next = (0..<nodeCount).map { state in offsets[state] }
        reached = 0
        stack = []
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

    /// Starts a walk at the first state not yet reached, if any.
    @Step private mutating func startWalk() -> Bool {
        let fresh = (1..<nodeCount + 1).filter { state in nodes.contains(state) && index[state - 1] == 0 }
        if fresh.isEmpty { return false }
        reach(fresh[0])
        return true
    }

    /// One move of the walk. Returns whether the walk goes on.
    @Step private mutating func walk() -> Bool {
        let state = path[path.count - 1]
        if next[state - 1] < offsets[state] {
            let target = targets[next[state - 1]]
            next[state - 1] += 1
            if nodes.contains(target) && index[target - 1] == 0 {
                reach(target)
            } else if stack.contains(target) && index[target - 1] < lowlink[state - 1] {
                lowlink[state - 1] = index[target - 1]
            }
        } else {
            if lowlink[state - 1] == index[state - 1] {
                let at = (0..<stack.count).filter { slot in stack[slot] == state }[0]
                groups.append(Set((at..<stack.count).map { slot in stack[slot] }))
                stack = (0..<at).map { slot in stack[slot] }
            }
            path = Array(path.dropLast())
            if !path.isEmpty && lowlink[state - 1] < lowlink[path[path.count - 1] - 1] {
                lowlink[path[path.count - 1] - 1] = lowlink[state - 1]
            }
        }
        return !path.isEmpty
    }

    @Step private mutating func answer() {
        asked = false
        outputs.split(into: groups)
    }

    private mutating func reach(_ state: Int) {
        reached += 1
        index[state - 1] = reached
        lowlink[state - 1] = reached
        stack.append(state)
        path.append(state)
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
        stack.allSatisfy { state in index[state - 1] > 0 && !groups.contains { group in group.contains(state) } }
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

    /// When the splitter is waiting for a request, its last answer covers the last request.
    @Invariant var answerCoversTheRequest: Bool {
        asked || Set((1..<nodeCount + 1).filter { state in groups.contains { group in group.contains(state) } }) == nodes
    }
}

@Outputs enum TarjanSplitterOutput: Hashable, Sendable {
    case split(into: [Set<Int>])
}
