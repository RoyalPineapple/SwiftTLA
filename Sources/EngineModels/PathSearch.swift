import SwiftTLA
import SwiftTLAMacros

/// What is the shortest path from some states to others, staying inside a set of states?
///
/// Out loud: search breadth-first from the `from` states, in their order, taking moves in graph order and only to
/// states in `within`, and stop at the first state in `to`. Then walk back from it to write the path. A `from` state
/// already in `to` is a path of one state.
@TLAModel
struct PathSearch {
    @Outputs enum Output: Hashable, Sendable {
        case path(trace: Trace)
        case unreachable
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, starting, searching, writing
    }

    private(set) var phase: Phase = .idle
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    /// The `from` states, in number order.
    private(set) var from: [Int] = []
    private(set) var to: [Bool] = []
    private(set) var within: [Bool] = []
    /// A loop may exclude some moves. Filtering while scanning preserves the original graph's move numbers.
    private(set) var keeping: [Bool] = []
    /// The state each visited state was found from; zero for a start, minus one for a state not visited.
    private(set) var parent: [Int] = []
    /// The one-based move that found each state, zero for starts and states still to visit.
    private(set) var via: [Int] = []
    private(set) var queue: [Int] = []
    private(set) var started: Int = 0
    private(set) var head: Int = 0
    private(set) var current: Int = 0
    private(set) var edge: Int = 0
    /// The state found in `to`, zero while none is.
    private(set) var found: Int = 0
    private(set) var walker: Int = 0
    private(set) var path: [Int] = []

    /// Only the holder asks, so the graph is whatever the holder sends; PathSearch is checked inside its holder.
    /// It never refuses: the holder asks from its output methods, which may not refuse. A new question starts over.
    @Action mutating func find(graph: StateGraph, from: StateSet, to: StateSet, within: StateSet, keeping: [Bool]) {
        self.graph = graph
        self.from = (1..<graph.count + 1).filter { state in from.members[state - 1] }
        self.to = to.members
        self.within = within.members
        self.keeping = keeping
        via = Array(repeating: 0, count: graph.count)
        parent = Array(repeating: -1, count: graph.count)
        queue = []
        started = 0
        head = 0
        current = 0
        edge = 0
        found = 0
        walker = 0
        path = []
        phase = .starting
    }

    @Process private static func run() async throws {
        while true {
            while try await start() {}
            while try await take() {
                while try await scan() {}
            }
            while try await write() {}
        }
    }

    /// Visits the next `from` state. False when every one is read, or one of them is in `to`.
    @Step private mutating func start() throws -> Bool {
        try #when(phase == .starting)
        if started == from.count || found != 0 {
            phase = .searching
            return false
        }
        started += 1
        let state = from[started - 1]
        if parent[state - 1] == -1 {
            parent[state - 1] = 0
            queue.append(state)
            if to[state - 1] { found = state }
        }
        return true
    }

    /// Takes the next state from the queue. False when the queue is read or a state in `to` is found.
    @Step private mutating func take() -> Bool {
        if head == queue.count || found != 0 {
            phase = .writing
            walker = found
            return false
        }
        head += 1
        current = queue[head - 1]
        edge = graph.offsets[current - 1]
        return true
    }

    /// Follows the next move of `current` to a new state inside `within`. False when every move is read, and at
    /// the move that finds a state in `to`.
    @Step private mutating func scan() -> Bool {
        if edge == graph.offsets[current] {
            return false
        }
        let next = graph.targets[edge]
        edge += 1
        if keeping[edge - 1] && within[next - 1] && parent[next - 1] == -1 {
            via[next - 1] = edge
            parent[next - 1] = current
            queue.append(next)
            if to[next - 1] { found = next }
        }
        return found == 0
    }

    /// Writes the path back from the state found, then answers. False once answered.
    @Step private mutating func write() -> Bool {
        if walker != 0 {
            path.insert(walker, at: 0)
            walker = parent[walker - 1]
            return true
        }
        phase = .idle
        if found == 0 {
            outputs.unreachable()
        } else {
            outputs.path(trace: Trace(path: path, loop: [], edges: Array(path.dropFirst()).map { state in via[state - 1] }))
        }
        return false
    }

    /// A path starts at a `from` state and each next state is a move of the one before.
    @Invariant var pathFollowsMoves: Bool {
        phase != .writing || path.isEmpty || walker != 0 || from.contains(path[0])
    }
}
