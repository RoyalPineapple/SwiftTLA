import SwiftTLA

/// One state of a run the kit found, and the step into it (nil for a starting state), as Swift prints the action.
public struct RunStep: Sendable, Equatable {
    public let action: String?
    public let fields: Fields
}

/// What a replay of a piece's finding in the full system found.
public enum ReplayResult: Sendable, Equatable {
    /// A run of the full system with the same projected states, ending where the claim fails. The finding is real.
    case found(run: [RunStep], statesSearched: Int)
    /// The search finished: no run of the full system matches. The piece's finding may be false.
    case notFound(statesSearched: Int)
    /// The search reached its state limit first.
    case limitReached(statesSearched: Int)

    public var statesSearched: Int {
        switch self {
        case .found(_, let states), .notFound(let states), .limitReached(let states): states
        }
    }
}

public struct ReplayError: Error, CustomStringConvertible {
    public let description: String
}

/// Where a replay must end on the full system.
public enum ReplayGoal: Sendable, Equatable {
    /// Anywhere the projected run ends: only the visible run is matched. Not enough to report a finding (a visible
    /// run can replay while the claim holds: catalog SS5).
    case visibleRunOnly
    /// In a state where the full system's invariant `claim` fails, by the full system's own check.
    case breaks(String)
    /// In a state where the full system's `@Reachable` claim `claim` is true.
    case reaches(String)
}

/// Searches the full system for a run whose states, projected onto `projection`, are the piece's `trace` projected
/// the same way, with stuttering allowed: a full step that leaves the projection unchanged is free, and so is a piece
/// step that leaves it unchanged.
///
/// Breadth-first over pairs (full state, position in the trace): a pair at position `i` has the projection of trace
/// state `i`; a step keeps the position when the projection stays the same and moves to `i + 1` when it becomes
/// trace state `i + 1`; any other step is dropped. With a goal other than `.visibleRunOnly`, the run must also end in
/// a state where the full system's own claim fails (or, for `.reaches`, is true), so a found run is a counterexample
/// (or witness) of the full system itself, judged on its real states. `maximumStates` bounds the pairs visited.
public func replay<Full: StateMachine>(
    _ trace: [Fields], projectedOnto projection: Projection, in initial: [Full], goal: ReplayGoal,
    maximumStates: Int = 1_000_000
) throws -> ReplayResult {
    var target: [Fields] = []
    for state in trace.map(projection.piece) where target.last != state { target.append(state) }
    guard !target.isEmpty else { throw ReplayError(description: "The trace is empty.") }
    let test: ReplayTest<Full.Property>
    switch goal {
    case .visibleRunOnly:
        test = .none
    case .breaks(let claim):
        guard let found = Full.property(named: claim), Full.invariantProperties.contains(found) else {
            throw ReplayError(description: "\(claim) is not an invariant of the full system: it cannot be replayed.")
        }
        test = .breaks(found)
    case .reaches(let claim):
        guard let found = Full.property(named: claim), Full.reachabilityProperties.contains(found) else {
            throw ReplayError(description: "\(claim) is not a @Reachable claim of the full system.")
        }
        test = .reaches(found)
    }

    typealias Key = ReplayKey<Full>
    typealias Node = ReplayNode<Full>
    var nodes: [Node] = []
    var seen: Set<Key> = []
    func isGoal(_ node: Node) throws -> Bool {
        guard node.position == target.count - 1 else { return false }
        switch test {
        case .none: return true
        case .breaks(let property):
            return try node.machine.violatedInvariants(checking: [property], atLevel: node.depth + 1).contains(property)
        case .reaches(let property):
            return try node.machine.matchedReachabilityProperties(checking: [property]).contains(property)
        }
    }
    func run(to index: Int) throws -> [RunStep] {
        var steps: [RunStep] = []
        var current: Int? = index
        while let at = current {
            let node = nodes[at]
            steps.append(RunStep(action: node.action.map { _reportValue($0) }, fields: try node.machine.fields))
            current = node.parent
        }
        return steps.reversed()
    }

    for machine in initial where projection.full(try machine.fields) == target[0] {
        guard seen.insert(Key(snapshot: machine.snapshot, position: 0)).inserted else { continue }
        nodes.append(Node(machine: machine, position: 0, depth: 0, parent: nil, action: nil))
        if try isGoal(nodes[nodes.count - 1]) { return .found(run: try run(to: nodes.count - 1), statesSearched: seen.count) }
    }
    var next = 0
    while next < nodes.count {
        let node = nodes[next]
        let from = next
        next += 1
        for (action, successor) in try node.machine.successors() {
            let projected = projection.full(try successor.fields)
            let position: Int
            if projected == target[node.position] {
                position = node.position
            } else if node.position + 1 < target.count, projected == target[node.position + 1] {
                position = node.position + 1
            } else {
                continue
            }
            guard seen.insert(Key(snapshot: successor.snapshot, position: position)).inserted else { continue }
            if seen.count > maximumStates { return .limitReached(statesSearched: seen.count - 1) }
            nodes.append(Node(machine: successor, position: position, depth: node.depth + 1, parent: from, action: action))
            if try isGoal(nodes[nodes.count - 1]) { return .found(run: try run(to: nodes.count - 1), statesSearched: seen.count) }
        }
    }
    return .notFound(statesSearched: seen.count)
}

/// A full state at a position of the trace.
private struct ReplayKey<Full: StateMachine>: Hashable {
    let snapshot: Full.Snapshot
    let position: Int
}

private struct ReplayNode<Full: StateMachine> {
    let machine: Full
    let position: Int
    let depth: Int
    let parent: Int?
    let action: Full.Action?
}

/// The shortest run of `initial`'s machine to a state where the invariant `claim` fails, by breadth-first search over
/// `successors()`. Nil when no reachable state within `maximumStates` breaks it. For a claim whose counterexample
/// the check report does not carry (the report's trace is for the first failing claim by name).
public func shortestCounterexample<Machine: StateMachine>(
    to claim: String, from initial: [Machine], maximumStates: Int = 1_000_000
) throws -> [RunStep]? {
    guard let property = Machine.property(named: claim), Machine.invariantProperties.contains(property) else {
        throw ReplayError(description: "\(claim) is not an invariant of \(Machine.self).")
    }
    var machines: [Machine] = []
    var parents: [(parent: Int?, action: Machine.Action?, depth: Int)] = []
    var seen: Set<Machine.Snapshot> = []
    func run(to index: Int) throws -> [RunStep] {
        var steps: [RunStep] = []
        var current: Int? = index
        while let at = current {
            steps.append(RunStep(action: parents[at].action.map { _reportValue($0) }, fields: try machines[at].fields))
            current = parents[at].parent
        }
        return steps.reversed()
    }
    func add(_ machine: Machine, parent: Int?, action: Machine.Action?, depth: Int) throws -> Bool {
        machines.append(machine)
        parents.append((parent, action, depth))
        return try machine.violatedInvariants(checking: [property], atLevel: depth + 1).contains(property)
    }
    for machine in initial where seen.insert(machine.snapshot).inserted {
        if try add(machine, parent: nil, action: nil, depth: 0) { return try run(to: machines.count - 1) }
    }
    var next = 0
    while next < machines.count, seen.count <= maximumStates {
        let machine = machines[next]
        let depth = parents[next].depth
        for (action, successor) in try machine.successors() where seen.insert(successor.snapshot).inserted {
            if try add(successor, parent: next, action: action, depth: depth + 1) { return try run(to: machines.count - 1) }
        }
        next += 1
    }
    return nil
}

private enum ReplayTest<Property> {
    case none
    case breaks(Property)
    case reaches(Property)
}
