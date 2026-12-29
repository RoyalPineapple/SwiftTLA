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

/// Live moves demanded by actor settling, including those omitted by a reduced subject graph.
package struct RunEvidence<M: StateMachine>: Sendable {
    struct Source: Sendable {
        let machine: M
        var permitted: Bool?
        var started = false
        var complete = false
        var sawInput = false
        var turnCount = 0
        var turns: Range<Int> = 0..<0
    }

    struct Turn: Sendable {
        let action: M.Action
        let inside: Int?
        let target: Int
        let permitted: Bool?
    }

    private var ids: [M.Identity: Int] = [:]
    private(set) var sources: [Source] = []
    private(set) var turns: [Turn] = []
    package var incomplete: Bool { sources.contains { $0.started && !$0.complete } }

    package init() {}

    /// Distinct swap groups can supply different concrete sources. A complete
    /// projection already covers its source, including repeated physical slots.
    package mutating func include(_ other: Self) {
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
            sources[id].sawInput = source.sawInput
            sources[id].turnCount = source.turnCount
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

    mutating func permitted(_ machine: M) throws -> Int? {
        let id = intern(machine)
        return try holds(id) ? id : nil
    }

    mutating func holds(_ id: Int) throws -> Bool {
        if let answer = sources[id].permitted { return answer }
        let answer = try sources[id].machine.satisfiesStateConstraint()
        sources[id].permitted = answer
        return answer
    }

    @discardableResult
    mutating func begin(_ source: M) -> Int {
        let id = intern(source)
        return begin(id)
    }

    @discardableResult
    mutating func begin(_ id: Int) -> Int {
        sources[id].started = true
        sources[id].turns = turns.count..<turns.count
        return id
    }

    func sawInput(at start: M) -> Bool? {
        guard let id = ids[start.snapshot], sources[id].complete else { return nil }
        return sources[id].sawInput
    }

    mutating func close(_ id: Int) {
        sources[id].complete = true
    }

    mutating func observe(_ outcome: MachineOutcome<M>, at source: Int, permitted: Bool?) throws {
        // The producer visits each plain binding before its outcomes, including
        // refusals. Choices within that binding keep the same scheduler position.
        let scheduled = M.self is any ScheduledSystem.Type
        if !scheduled, case .attempt(let action) = outcome {
            if M._isInput(action) { sources[source].sawInput = true } else { sources[source].turnCount += 1 }
        }
        guard case .step(let step) = outcome else { return }
        let target = intern(step.successor)
        // Actor turns must change the state or publish an effect. This is
        // independent of the fairness obligations of a service call.
        if source == target, step.outputs.isEmpty,
           try step.successor is any ScheduledSystem || saysNothing(step.successor) { return }
        let site = scheduled ? step.inside : M._isInput(step.action) ? nil : sources[source].turnCount
        turns.append(.init(action: step.action, inside: site, target: target, permitted: permitted))
        let first = sources[source].turns.lowerBound
        sources[source].turns = first..<turns.count
    }
}

extension CheckerRun {
    /// Extend actor coverage only at an unvisited concrete source. A stopped
    /// prefix cannot establish settling and must never be attempted again.
    static func complete<M: LiveMachine>(_ id: Int, evidence: inout RunEvidence<M>) throws {
        if evidence.sources[id].started { return }
        evidence.begin(id)
        try PendingSource(evidence.sources[id].machine).visit { outcome in
            try evidence.observe(outcome, at: id, permitted: nil)
            return true
        }
        evidence.close(id)
    }

    static func actor<M: LiveMachine>(
        from permitted: [Int], maximumStates: Int, evidence: inout RunEvidence<M>
    ) throws -> SettlingGraph<M> {
        var topology = PhysicalRows()
        var discovery = Discovery.Writer(maximumStates: maximumStates, directory: nil)
        // The actor scope can start at different roots or omit a busy input. Renumber
        // only its references. The subject producer owns all machines and actions.
        var sources: [Int] = []
        var slots: [Int] = []
        var index: [Int: Int] = [:]
        var labels: [Int] = []
        var turns = ActorTurns<M>()
        var collector = try CheckerRun(concreteLimit: maximumStates)
        func collect(_ topology: inout PhysicalRows, _ discovery: inout Discovery.Writer) throws -> Checker.Output {
            try CheckerRun.collect(permitted, ask: { try collector.ask($0) }, initial: { raw in
                let before = sources.count
                let id = try collector.admit(raw, key: raw, states: &sources, index: &index)
                if id == before {
                    try topology.root(id + 1)
                    try discovery.append(id: id, source: nil, slot: 0, occurrence: id,
                                         machine: evidence.sources[raw].machine, action: nil)
                }
                return nil
            }, expand: { source, probe in
                guard !probe, sources.indices.contains(source) else { throw ExplorationError.configurationMismatch }
                let raw = sources[source]
                let state = evidence.sources[raw].machine
                try turns.observe(raw, evidence: &evidence) { position, turn, move in
                    let before = sources.count
                    let id = try collector.admit(move.target, key: move.target, states: &sources, index: &index)
                    slots.append(position)
                    labels.append(turn ?? -1)
                    let slot = slots.count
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
        let graph = try topology.finish(count: sources.count, complete: true)
        return SettlingGraph(graph: graph, evidence: evidence, sources: sources, slots: slots, turns: labels,
                             discovery: try discovery.finish(), counts: turns.turnCounts,
                             turnCount: turns.turns.count, leavesScope: turns.leavesScope)
    }
}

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

    mutating func observe(_ id: Int, evidence: inout RunEvidence<Machine>,
                          _ accept: (Int, Int?, RunEvidence<Machine>.Turn) throws -> Void) throws {
        try CheckerRun.complete(id, evidence: &evidence)
        guard evidence.sources[id].complete else { throw SettleCheckError.incomplete }
        let state = evidence.sources[id].machine
        let scheduled = state as? any ScheduledSystem
        let layout = scheduled?.layout
        let elsewhere = layout?.exempt ?? Machine._liveLinkedRunners.reduce(into: Set<Int>()) { $0.formUnion($1) }
        turnCounts.append(layout?.count ?? evidence.sources[id].turnCount)
        let row = evidence.sources[id].turns
        // Busy is a fact of the raw row, before either constraint. A blocked input
        // can precede its blocker, so inspect the existing slots before accepting any.
        var ownBusy = false
        var active: Bool?
        for slot in row {
            let move = evidence.turns[slot]
            if scheduled == nil, let position = move.inside {
                if active == nil { active = try !Machine.hasProcess || state._hasUnfinishedProcess }
                if active == false { continue }
                guard position > 0 else { throw SettleCheckError.noWitness }
            }
            if let step = move.inside, !elsewhere.contains(step) { ownBusy = true }
        }
        // Use the physical slots again. Preserve the order of inputs and exempt
        // linked turns without constructing a second list of occurrences.
        for slot in row {
            let physical = evidence.turns[slot]
            let turn: Int?
            if active == false && physical.inside != nil { continue }
            if let step = physical.inside {
                let number = turns[step] ?? turns.count
                turns[step] = number
                turn = number
            } else {
                if ownBusy || physical.target == id { continue }
                turn = nil
            }
            let allowed: Bool
            if !Machine.hasActionConstraint {
                allowed = true
            } else if let seen = physical.permitted {
                allowed = seen
            } else {
                // A supplemental source has no admission observation in the primary scope.
                allowed = try state.satisfiesActionConstraint(to: evidence.sources[physical.target].machine)
            }
            guard allowed, try evidence.holds(physical.target) else {
                if turn != nil { leavesScope = true }
                continue
            }
            try accept(slot, turn, physical)
        }
    }
}
