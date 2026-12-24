import SwiftTLA
import SwiftTLAMacros

/// A check of an author's model, made of the engine's own models.
///
/// Out loud: explore every state the model can reach. If a state breaks a safety claim, find the shortest path to
/// it, have the author's code replay it, and report it. A path that does not replay is a bug in the checker.
///
/// [dent] Liveness (FairLoopSearch) is not wired yet.
@TLAModel
struct Checker {
    @Outputs enum Output: Hashable, Sendable {
        /// Exploring's questions for the outer edge, passed through.
        case initialStates
        case expand(state: Int)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        case admitted(state: Int)
        case retained, skipped
        /// Replay's question: does the author's model take this move?
        case confirm(from: Int, to: Int)
        /// The verdict. A broken claim's path ends at the state before the arrival that broke it.
        case holds
        case broken(path: [Int])
        case deadlock(path: [Int])
        case goal(path: [Int])
        case stateLimit
        case noInitialStates
        /// The checker contradicted itself: a path it found does not exist, or the author's code does not take it.
        case checkerBug
    }

    enum Finding: String, CaseIterable, Sendable {
        case none, broken, deadlock, goal
    }

    let budget: Int

    @Owned private(set) var explore: Explore
    @Owned private(set) var paths = PathSearch()
    @Owned private(set) var replay = Replay()

    /// What the path being searched for and replayed shows.
    private(set) var finding: Finding = .none

    init(budget: Int) {
        self.budget = budget
        explore = Explore(budget: budget, stopOnViolation: true, stopOnReachability: false)
    }

    @Action mutating func start() throws { try explore.start() }
    @Action mutating func arrive(@In([false, true]) frozen: Bool, @In([false, true]) permitted: Bool) throws {
        try explore.arrive(frozen: frozen, permitted: permitted)
    }
    @Action mutating func constraint(@In([false, true]) holds: Bool) throws { try explore.constraint(holds: holds) }
    @Action mutating func identity(@In(0...3) seen: Int, @In([false, true]) moved: Bool) throws {
        try explore.identity(seen: seen, moved: moved)
    }
    @Action mutating func probed() throws { try explore.probed() }
    @Action mutating func observedGoal(@In([false, true]) found: Bool) throws { try explore.observedGoal(found: found) }
    @Action mutating func safety(@In([false, true]) violation: Bool) throws { try explore.safety(violation: violation) }
    @Action mutating func initialsDone() throws { try explore.initialsDone() }
    @Action mutating func expanded(@In([false, true]) stopped: Bool) throws { try explore.expanded(stopped: stopped) }
    @Action mutating func stepped(@In([false, true]) taken: Bool) throws { try replay.stepped(taken: taken) }

    @Outputs(of: \Self.explore)
    private mutating func explored(_ output: Explore.Output) throws {
        switch output {
        case .initialStates: outputs.initialStates()
        case .expand(let state): outputs.expand(state: state)
        case .checkConstraint: outputs.checkConstraint()
        case .lookUpIdentity: outputs.lookUpIdentity()
        case .probeTemporal: outputs.probeTemporal()
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal: outputs.temporal()
        case .admitted(let state): outputs.admitted(state: state)
        case .retained: outputs.retained()
        case .skipped: outputs.skipped()
        case .explored: outputs.holds()
        case .stateLimit: outputs.stateLimit()
        case .noInitialStates: outputs.noInitialStates()
        case .broken(let at, let offsets, let targets, let initial):
            try search(.broken, to: at, offsets: offsets, targets: targets, initial: initial)
        case .deadlock(let at, let offsets, let targets, let initial):
            try search(.deadlock, to: at, offsets: offsets, targets: targets, initial: initial)
        case .goal(let at, let offsets, let targets, let initial):
            try search(.goal, to: at, offsets: offsets, targets: targets, initial: initial)
        }
    }

    /// Finds the shortest path to `state`. A finding at an initial arrival (`state` zero) has an empty path.
    private mutating func search(_ kind: Finding, to state: Int, offsets: [Int], targets: [Int], initial: [Int]) throws {
        let count = offsets.count - 1
        if state == 0 {
            report(kind, path: [])
        } else {
            try paths.find(offsets: offsets, targets: targets, from: initial,
                           to: (1...max(count, 1)).map { $0 == state }, within: Array(repeating: true, count: count))
            finding = kind
        }
    }

    private mutating func report(_ kind: Finding, path: [Int]) {
        switch kind {
        case .broken: outputs.broken(path: path)
        case .deadlock: outputs.deadlock(path: path)
        case .goal: outputs.goal(path: path)
        case .none: outputs.checkerBug()
        }
    }

    @Outputs(of: \Self.paths)
    private mutating func found(_ output: PathSearch.Output) throws {
        switch output {
        case .path(let states): try replay.replay(path: states)
        case .unreachable: outputs.checkerBug()
        }
    }

    @Outputs(of: \Self.replay)
    private mutating func replayed(_ output: Replay.Output) {
        switch output {
        case .confirm(let from, let to): outputs.confirm(from: from, to: to)
        case .diverged: outputs.checkerBug()
        case .confirmed(let path): report(finding, path: path)
        }
    }
}
