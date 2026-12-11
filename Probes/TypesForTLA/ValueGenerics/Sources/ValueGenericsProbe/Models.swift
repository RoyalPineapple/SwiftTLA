/// HourClock with its domain in a type: no `TypeOK`, no configured bound.
enum HourClock {
    typealias Hour = Bounded<1, 12>

    struct State: Hashable, Sendable { var hour: Hour }

    static var initial: [State] { Hour.all.map(State.init) }

    /// `hour % 12 + 1` is ordinary run-time arithmetic in the step body; the result's domain is checked by
    /// `Hour.init?`, so a wrong step fails at the step, not as a later invariant violation.
    static func tick(_ state: State) -> State? {
        Hour(state.hour.value % 12 + 1).map(State.init)
    }
}

/// A token ring over `N` nodes, `N` in the type. `Ring<3>` is the model with `CONSTANT N = 3`; there is no
/// configuration to get wrong, and `Ring<3>.State` cannot hold four slots.
enum Ring<let N: Int> {
    typealias Node = Bounded<1, N>

    struct State: Hashable, Sendable {
        var holder: Node
        var visited: Slots<N, Bool>
    }

    static var initial: [State] {
        Node.all.map { node in
            var visited = Slots<N, Bool>(repeating: false)
            visited[node] = true
            return State(holder: node, visited: visited)
        }
    }

    static func pass(_ state: State) -> State? {
        guard let next = Node(state.holder.value % N + 1) else { return nil }
        var successor = state
        successor.holder = next
        successor.visited[next] = true
        return successor
    }

    /// The TLA+ the export would write. Every constant and domain comes from the type, not from a value
    /// someone typed into a `.cfg`.
    static var tla: (module: String, cfg: String) {
        ("""
        CONSTANT N
        Node == 1..N
        VARIABLES holder, visited
        \\* Implied by the Swift types (exported only if idea 4 is adopted):
        \\* TypeOK == holder \\in Node /\\ visited \\in [Node -> BOOLEAN]
        """, "CONSTANT N = \(N)")
    }
}

/// Exhaustive search, the way the generated machine's checker does it.
func reachable<State: Hashable>(from initial: [State], next: (State) -> [State]) -> Set<State> {
    var seen = Set(initial), queue = initial
    while let state = queue.popLast() {
        for successor in next(state) where seen.insert(successor).inserted { queue.append(successor) }
    }
    return seen
}
