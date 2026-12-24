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
        case expand(state: StateID)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        case admitted(state: StateID)
        case retained, skipped
        /// Replay's question: does the author's model take this move?
        case confirm(from: StateID, to: StateID)
        /// The safety verdict. A broken claim's or a goal's trace ends at the state before the arrival that broke it,
        /// and is empty when an initial arrival did.
        /// [dent] Three cases for `Verdict` until a shared enum with payloads is a value.
        case holds
        case broken(trace: Trace)
        case undecided(reason: Reason)
        case deadlock(trace: Trace)
        case goal(trace: Trace)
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
        case .stateLimit: outputs.undecided(reason: .stateLimit)
        case .noInitialStates: outputs.noInitialStates()
        case .broken(let from, let graph): try search(.broken, to: from, in: graph)
        case .deadlock(let at, let graph): try search(.deadlock, to: at.number, in: graph)
        case .goal(let from, let graph): try search(.goal, to: from, in: graph)
        }
    }

    /// Finds the shortest path to `state`. A finding at an initial arrival (`state` zero) has an empty path.
    private mutating func search(_ kind: Finding, to state: Int, in graph: StateGraph) throws {
        if state == 0 {
            report(kind, trace: Trace(path: [], loop: []))
        } else {
            let states = 1..<graph.count + 1
            try paths.find(graph: graph, from: StateSet(members: states.map { graph.initial.contains($0) }),
                           to: StateSet(members: states.map { $0 == state }),
                           within: StateSet(members: states.map { _ in true }))
            finding = kind
        }
    }

    private mutating func report(_ kind: Finding, trace: Trace) {
        switch kind {
        case .broken: outputs.broken(trace: trace)
        case .deadlock: outputs.deadlock(trace: trace)
        case .goal: outputs.goal(trace: trace)
        case .none: outputs.checkerBug()
        }
    }

    @Outputs(of: \Self.paths)
    private mutating func found(_ output: PathSearch.Output) throws {
        switch output {
        case .path(let trace): try replay.replay(trace: trace)
        case .unreachable: outputs.checkerBug()
        }
    }

    @Outputs(of: \Self.replay)
    private mutating func replayed(_ output: Replay.Output) {
        switch output {
        case .confirm(let from, let to): outputs.confirm(from: from, to: to)
        case .diverged: outputs.checkerBug()
        case .confirmed(let trace): report(finding, trace: trace)
        }
    }
}
