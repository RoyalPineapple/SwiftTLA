extension CheckerRun {
    /// Only the authored Checker schedules sources. Stream each response back
    /// before asking for another start or expanding another source. Return the
    /// first non-collection request to the caller that owns its evidence.
    static func collect<Start>(
        _ starts: [Start], ask: (Checker.StepInput) throws -> Checker.Output,
        initial: (Start) throws -> Checker.Output?,
        expand: (_ source: Int, _ probe: Bool) throws -> Checker.Output
    ) throws -> Checker.Output {
        guard case .initialStates = try ask(.start) else { throw ComposedRefusal(action: "expected initial states") }
        var interrupted: Checker.Output?
        for start in starts {
            interrupted = try initial(start)
            if interrupted != nil { break }
        }
        var question = try interrupted ?? ask(.initialsDone)
        while true {
            switch question {
            case .expand(let state):
                try Task.checkCancellation()
                question = try expand(state.number - 1, false)
            case .probeStop(let state):
                try Task.checkCancellation()
                question = try expand(state.number - 1, true)
            default: return question
            }
        }
    }

    /// The scope already selected its concrete starts and occurrences. It
    /// needs no claims or second numbered graph from the checker.
    init(concreteLimit limit: Int) throws {
        guard limit > 0 else { throw ExplorationError.invalidStateLimit(limit) }
        self.init(configuration: .init(budget: limit, goals: 0, invariants: 0, usesView: false,
            frozenFields: 0, shorterStops: false, stopOnViolation: false, stopOnReachability: false,
            retainGraph: false, temporalClaims: 0))
    }

    /// Intern into the consumer's actual state column. Every accepted
    /// occurrence still refers to its own edge, including repeated targets.
    mutating func admit<State, Key: Hashable>(
        _ state: State, key: Key, states: inout [State], index: inout [Key: Int]
    ) throws -> Int {
        let known = index[key]
        switch try review(permitted: true, constraint: { true }, identity: { (known, false) }) {
        case .admitted(let assigned) where known == nil && assigned.number == states.count + 1:
            let id = states.count
            states.append(state)
            index[key] = id
            return id
        case .retained(let assigned):
            guard let known, known == assigned.number - 1 else { throw ExplorationError.configurationMismatch }
            return known
        case .finished(.stateLimit):
            throw ExplorationError.stateLimitExceeded(checker.budget)
        default: throw ComposedRefusal(action: "invalid concrete arrival")
        }
    }
}

/// Facts for the concrete scopes requested by #check. Intern each value once.
/// Service coverage needs only unfinished sources and the existential answer.
/// Only the actor consumes the projection of physical slots onto live moves.
package struct RunEvidence<M: StateMachine>: Sendable {
    struct Source: Sendable {
        let machine: M
        var permitted: Bool?
        var started = false
        var complete = false
        var turns: Range<Int> = 0..<0
    }

    struct Turn: Sendable {
        let action: M.Action
        let inside: Int?
        let target: Int
        let permitted: Bool?
    }

    private var ids: [M.Snapshot: Int] = [:]
    private(set) var sources: [Source] = []
    private(set) var turns: [Turn] = []
    package private(set) var stutters = false
    package var incomplete: Bool { sources.contains { $0.started && !$0.complete } }

    package init() {}

    /// Distinct swap groups can supply different concrete sources. A complete
    /// projection already covers its source, including repeated physical slots.
    package mutating func include(_ other: Self) {
        stutters = stutters || other.stutters
        let mapped = other.sources.map { intern($0.machine) }
        for (i, source) in other.sources.enumerated() {
            let id = mapped[i]
            if sources[id].permitted == nil { sources[id].permitted = source.permitted }
            guard !sources[id].complete, source.started else { continue }
            let start = turns.count
            for slot in source.turns {
                let turn = other.turns[slot]
                turns.append(.init(action: turn.action, inside: turn.inside,
                                   target: mapped[turn.target], permitted: turn.permitted))
            }
            sources[id].turns = start..<turns.count
            sources[id].started = true
            sources[id].complete = source.complete
        }
    }

    @discardableResult
    mutating func intern(_ value: M) -> Int {
        if let id = ids[value.snapshot] { return id }
        let id = sources.count
        ids[value.snapshot] = id
        sources.append(.init(machine: value))
        return id
    }

    mutating func checked(_ machine: M, holds: Bool) {
        let id = intern(machine)
        sources[id].permitted = holds
    }

    mutating func holds(_ machine: M) throws -> Bool {
        let id = intern(machine)
        if let answer = sources[id].permitted { return answer }
        let answer = try machine.satisfiesStateConstraint()
        sources[id].permitted = answer
        return answer
    }

    @discardableResult
    mutating func begin(_ source: M) -> Int {
        let id = intern(source)
        sources[id].started = true
        sources[id].turns = turns.count..<turns.count
        return id
    }

    mutating func close(_ id: Int) {
        sources[id].complete = true
    }

    @discardableResult
    mutating func observe(_ step: MachineStep<M>, at source: Int, permitted: Bool?, actor: Bool) throws -> Int {
        let next = step.successor
        let target = intern(next)
        if source == target, step.outputs.isEmpty {
            // Scheduled turns publish on the occurrence. Plain models carry
            // their requests on the arrival instead.
            guard actor || step.answered else { return target }
            let silent = try next is any ScheduledSystem || saysNothing(next)
            if silent {
                if step.answered { stutters = true }
                return target
            }
        }
        if actor {
            turns.append(.init(action: step.action, inside: step.inside, target: target, permitted: permitted))
            let first = sources[source].turns.lowerBound
            sources[source].turns = first..<turns.count
        }
        return target
    }
}

extension CheckerRun {
    /// Extend only concrete coverage omitted by admission or reduction. The
    /// search that delivered a prefix owns it. A stopped row cannot be retried.
    static func complete<M: StateMachine>(
        _ machine: M, evidence: inout RunEvidence<M>, actor: Bool,
        onTarget: (Int) throws -> Void = { _ in }
    ) throws -> Int {
        let id = evidence.intern(machine)
        if evidence.sources[id].started { return id }
        evidence.begin(machine)
        var stopped = false
        try PendingSource(machine).visit { outcome in
            guard case .step(let step) = outcome else { return true }
            let target = try evidence.observe(step, at: id, permitted: nil, actor: actor)
            if !actor && evidence.stutters {
                stopped = true
                return false
            }
            try onTarget(target)
            return true
        }
        if !stopped { evidence.close(id) }
        return id
    }

    static func actor<M: LiveMachine>(
        from permitted: [M], maximumStates: Int, evidence: inout RunEvidence<M>
    ) throws -> SettlingGraph<M> {
        var topology = PhysicalRows()
        var discovery = Discovery.Writer(maximumStates: maximumStates, directory: nil)
        var columns = CheckedColumns<M, RunMove<M.Action>>()
        var index: [M.Snapshot: Int] = [:]
        var turns = ActorTurns<M>()
        var collector = try CheckerRun(concreteLimit: maximumStates)
        func collect(_ topology: inout PhysicalRows, _ discovery: inout Discovery.Writer) throws -> Checker.Output {
            try CheckerRun.collect(permitted, ask: { try collector.ask($0) }, initial: { start in
                let before = columns.states.count
                let id = try collector.admit(start, key: start.snapshot, states: &columns.states, index: &index)
                if id == before {
                    try topology.root(id + 1)
                    try discovery.append(id: id, source: nil, slot: 0, occurrence: id, machine: start, action: nil)
                }
                return nil
            }, expand: { source, probe in
                guard !probe, columns.states.indices.contains(source) else { throw ExplorationError.configurationMismatch }
                let state = columns.states[source]
                try turns.observe(state, evidence: &evidence) { move, target in
                    let before = columns.states.count
                    let id = try collector.admit(target, key: target.snapshot, states: &columns.states, index: &index)
                    columns.moves.append(move)
                    let slot = columns.moves.count
                    try topology.append(from: source + 1, to: id + 1, slot: slot)
                    if id == before {
                        try discovery.append(id: id, source: source, slot: slot, occurrence: slot, machine: state, action: move.action)
                    }
                }
                try topology.close(source + 1)
                return try collector.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
            })
        }
        let end = try collect(&topology, &discovery)
        guard case .finished(.exhausted) = end else {
            if case .finished(.stateLimit) = end { throw ExplorationError.stateLimitExceeded(maximumStates) }
            throw SettleCheckError.noWitness
        }
        let graph = try topology.finish(count: columns.states.count, complete: true)
        try columns.verify(graph)
        return SettlingGraph(graph: graph, columns: columns, discovery: discovery.finish(),
                                 counts: turns.turnCounts, turnCount: turns.turns.count, leavesScope: turns.leavesScope)
    }

    /// Every successor of an observed source was interned at the callback,
    /// including excluded arrivals and concrete targets redirected by VIEW.
    package static func service<M: StateMachine>(
        from starts: [M], maximumStates: Int, evidence: inout RunEvidence<M>
    ) throws -> Bool? {
        if evidence.stutters { return true }
        guard !starts.isEmpty else { return false }
        for start in starts { evidence.intern(start) }
        guard maximumStates > 0, evidence.sources.count <= maximumStates else { return nil }
        let missing = evidence.sources.indices.filter { !evidence.sources[$0].started }
        guard !missing.isEmpty else { return evidence.incomplete ? nil : false }
        let available = maximumStates - evidence.sources.count + missing.count
        var collector = try CheckerRun(concreteLimit: available)
        var states: [Int] = []
        var index: [Int: Int] = [:]
        func admit(_ id: Int) throws {
            _ = try collector.admit(id, key: id, states: &states, index: &index)
        }
        let known = evidence.sources.count
        do {
            let end = try collect(missing, ask: { try collector.ask($0) }, initial: { start in
                try admit(start)
                return nil
            }, expand: { source, probe in
                guard !probe, states.indices.contains(source) else { throw ExplorationError.configurationMismatch }
                let machine = evidence.sources[states[source]].machine
                _ = try complete(machine, evidence: &evidence, actor: false) { id in
                    if id >= known { try admit(id) }
                }
                if evidence.stutters { throw ServiceScan.stop }
                return try collector.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
            })
            if case .finished(.exhausted) = end, !evidence.incomplete { return false }
            return nil
        } catch ServiceScan.stop {
            return true
        } catch ExplorationError.stateLimitExceeded {
            return nil
        }
    }
}

private enum ServiceScan: Error { case stop }

/// A model of its own keeps its requests on the arrival. Reading the requests does not take the step again.
func saysNothing(_ machine: some StateMachine) throws -> Bool {
    if let member = machine as? any SystemMemberMachine { return try member._systemStep().requests.isEmpty }
    return try machine.describeEffects(arrivingAt: machine.snapshot).isEmpty
}

/// The actor accepts an input only at a quiet boundary.
private struct ActorTurns<Machine: LiveMachine> {
    var turns: [Int: Int] = [:]
    var turnCounts: [Int] = []
    var leavesScope = false

    typealias Move = RunMove<Machine.Action>

    mutating func observe(_ state: Machine, evidence: inout RunEvidence<Machine>,
                          _ accept: (Move, Machine) throws -> Void) throws {
        let id = try CheckerRun.complete(state, evidence: &evidence, actor: true)
        guard evidence.sources[id].complete else { throw SettleCheckError.incomplete }
        let scheduled = state as? any ScheduledSystem
        let layout = scheduled?.layout
        let elsewhere = layout?.exempt ?? Machine._liveLinkedRunners.reduce(into: Set<Int>()) { $0.formUnion($1) }
        // A plain model numbers each member by its position among the turn candidates, including refused ones.
        // The system scheduler supplies the inside number, including deliveries, live copies and nested runners.
        let candidates = scheduled == nil ? try state.actionCandidates().filter { !Machine._isInput($0) } : []
        let memberSlots = Dictionary(candidates.enumerated().map { ($0.element, $0.offset + 1) },
                                     uniquingKeysWith: { first, _ in first })
        turnCounts.append(layout?.count ?? candidates.count)
        var ordered: [(slot: Int, turn: Int?)] = []
        var ownBusy = false
        for slot in evidence.sources[id].turns {
            let occurrence = evidence.turns[slot]
            let action = occurrence.action
            let step: Int?
            if scheduled != nil {
                step = occurrence.inside
            } else if Machine._isInput(action) {
                step = nil
            } else {
                if Machine.hasProcess, try !state._hasUnfinishedProcess { continue }
                guard let member = memberSlots[action] else { throw SettleCheckError.noWitness }
                step = member
            }
            if let step {
                let number = turns[step] ?? turns.count
                turns[step] = number
                ordered.append((slot, number))
                if !elsewhere.contains(step) { ownBusy = true }
            } else if occurrence.target != id {
                ordered.append((slot, nil))
            }
        }
        // The system scheduler emits an input only at a quiet boundary. An authored input may be
        // evaluated while a process runs, but it does not start the actor's next run there.
        // Keep physical order, including an input before an exempt linked turn. Constraints are
        // evaluated after busy detection. An excluded own turn must still block the input.
        for edge in ordered {
            if ownBusy && edge.turn == nil { continue }
            let physical = evidence.turns[edge.slot]
            let target = evidence.sources[physical.target].machine
            let allowed: Bool
            if !Machine.hasActionConstraint {
                allowed = true
            } else if let seen = physical.permitted {
                allowed = seen
            } else {
                // A supplemental source has no admission observation in the primary scope.
                allowed = try state.satisfiesActionConstraint(to: target)
            }
            guard allowed, try evidence.holds(target) else {
                if edge.turn != nil { leavesScope = true }
                continue
            }
            try accept(Move(action: physical.action, turn: edge.turn), target)
        }
    }
}
