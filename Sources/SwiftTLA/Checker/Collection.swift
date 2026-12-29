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

/// Actor eligibility is an annotation of the checker's physical rows. Only an
/// occurrence outside those rows needs its own concrete action and target.
package struct RunEvidence<M: StateMachine>: Sendable {
    struct Source: Sendable {
        var permitted: Bool?
        var started = false
        var complete = false
        var sawInput = false
        var turnCount = 0
        var turns: Range<Int> = 0..<0
        var active: Bool?
    }

    struct Turn: Sendable {
        let action: M.Action
        let target: Int
        let permitted: Bool?
    }

    struct Site: Sendable {
        let inside: Int?
        // The physical slot is one-based. Zero is an excluded move, which
        // still counts for busy and scope escape. Negative indices name extra moves.
        let slot: Int
    }

    struct Rows: Sendable {
        let graph: StateGraph
        let discovery: Discovery
        let values: [M.Identity]
        let actions: [M.Action]
        let receipts: [Int: TurnReceipt]
    }

    private(set) var rows: Rows?
    private(set) var sources: [Source] = []
    private(set) var turns: [Site] = []
    private var additional: [M] = []
    private var extra: [Turn] = []
    private var extraReceipts: [Int: TurnReceipt] = [:]
    private var ids: [M.Identity: Int] = [:]
    private var startAnswers: [M.Identity: Bool] = [:]
    private var redirected: [Int: M] = [:]
    private var collecting: Bool
    private var retainedSlot = 0
    private var indexed = 0
    package var incomplete: Bool { collecting || sources.contains { $0.started && !$0.complete } }

    package init(retaining: Bool = false) { collecting = retaining }

    /// The generated subject is the stored value. A composed subject has a
    /// value-only wrapper around the saved transport. Neither runs an initializer.
    private static var projectsStoredValues: Bool {
        (M.self == M.Identity.self && M.self is any GeneratedModelMachine.Type) || M.self is any ScheduledSystem.Type
    }

    func machine(at id: Int) -> M {
        guard let rows, Self.projectsStoredValues else { return additional[id] }
        if id >= rows.values.count { return additional[id - rows.values.count] }
        let value = rows.values[id]
        if let direct = value as? M { return direct }
        guard let system = M.self as? any ScheduledSystem.Type, let snapshot = value as? SystemSnapshot,
              let restored = system.init(snapshot: snapshot) as? M else {
            preconditionFailure("An actor must match its own collected state")
        }
        return restored
    }

    mutating func admitted(_ machine: M, as id: Int, initial: Bool) throws {
        guard collecting else { return }
        guard id == sources.count else { throw ExplorationError.configurationMismatch }
        if !Self.projectsStoredValues { additional.append(machine) }
        sources.append(.init(permitted: true))
        if initial {
            ids[machine.snapshot] = id
            startAnswers[machine.snapshot] = nil
        }
    }

    mutating func retained(_ slot: Int, redirect: M?) {
        guard collecting else { return }
        retainedSlot = slot
        if let redirect { redirected[slot] = redirect }
    }

    mutating func attach(_ rows: Rows) throws {
        guard collecting else { return }
        guard rows.graph.count == sources.count, rows.values.count == sources.count,
              rows.actions.count == rows.graph.targets.count else {
            throw ExplorationError.configurationMismatch
        }
        self.rows = rows
        collecting = false
        // A redirect is a concrete actor arrival, never a move to the representative.
        if !redirected.isEmpty {
            for index in turns.indices {
                let site = turns[index]
                guard let actual = redirected[site.slot] else { continue }
                let target = intern(actual)
                sources[target].permitted = true
                extra.append(.init(action: rows.actions[site.slot - 1], target: target, permitted: true))
                extraReceipts[extra.count] = rows.receipts[site.slot]
                turns[index] = Site(inside: site.inside, slot: -extra.count)
            }
            redirected = [:]
        }
    }

    func move(at position: Int) -> Turn? {
        let slot = turns[position].slot
        if slot < 0 { return extra[-slot - 1] }
        guard slot > 0, let rows else { return nil }
        return Turn(action: rows.actions[slot - 1], target: rows.graph.targets[slot - 1] - 1, permitted: true)
    }

    func receipt(at position: Int) -> TurnReceipt? {
        let slot = turns[position].slot
        return slot < 0 ? extraReceipts[-slot] : rows?.receipts[slot]
    }

    /// Different swap groups can supply additional concrete sources. An
    /// already complete source needs neither another expansion nor new slots.
    package mutating func include(_ other: Self) {
        startAnswers.merge(other.startAnswers) { first, _ in first }
        let mapped = other.sources.indices.map { intern(other.machine(at: $0)) }
        for (i, source) in other.sources.enumerated() {
            let id = mapped[i]
            if sources[id].permitted == nil { sources[id].permitted = source.permitted }
            guard !sources[id].started, source.started else { continue }
            let start = turns.count
            for slot in source.turns {
                let inside = other.turns[slot].inside
                if let turn = other.move(at: slot) {
                    extra.append(.init(action: turn.action, target: mapped[turn.target], permitted: turn.permitted))
                    extraReceipts[extra.count] = other.receipt(at: slot)
                    turns.append(.init(inside: inside, slot: -extra.count))
                } else {
                    turns.append(.init(inside: inside, slot: 0))
                }
            }
            sources[id].turns = start..<turns.count
            sources[id].started = true
            sources[id].complete = source.complete
            sources[id].sawInput = source.sawInput
            sources[id].turnCount = source.turnCount
        }
    }

    /// No second identity table for an ordinary retained check. Only a
    /// supplemental arrival needs to locate a non-root concrete source.
    @discardableResult
    mutating func intern(_ value: M) -> Int {
        let key = value.snapshot
        if let id = ids[key] { return id }
        while indexed < sources.count {
            ids[machine(at: indexed).snapshot] = indexed
            indexed += 1
        }
        if let id = ids[key] { return id }
        let id = sources.count
        ids[key] = id
        sources.append(.init(permitted: startAnswers[key]))
        additional.append(value)
        indexed += 1
        return id
    }

    mutating func checked(_ machine: M, holds: Bool, initial: Bool) {
        if collecting {
            if initial && ids[machine.snapshot] == nil { startAnswers[machine.snapshot] = holds }
        } else {
            let id = intern(machine)
            sources[id].permitted = holds
        }
    }

    mutating func permitted(_ machine: M) throws -> Int? {
        if startAnswers[machine.snapshot] == false { return nil }
        let id = intern(machine)
        return try holds(id) ? id : nil
    }

    mutating func holds(_ id: Int) throws -> Bool {
        if let answer = sources[id].permitted { return answer }
        let answer = try machine(at: id).satisfiesStateConstraint()
        sources[id].permitted = answer
        return answer
    }

    mutating func active(_ id: Int) throws -> Bool where M: LiveMachine {
        if let result = sources[id].active { return result }
        let result = try !M.hasProcess || machine(at: id)._hasUnfinishedProcess
        sources[id].active = result
        return result
    }

    mutating func begin(_ source: M, at position: Int) -> Int {
        let id = collecting ? position : intern(source)
        begin(id)
        return id
    }

    mutating func begin(_ id: Int) {
        sources[id].started = true
        sources[id].turns = turns.count..<turns.count
    }

    func sawInput(at start: M) -> Bool? {
        guard let id = ids[start.snapshot], sources[id].complete else { return nil }
        return sources[id].sawInput
    }

    mutating func close(_ id: Int) {
        sources[id].complete = true
    }

    mutating func observe(_ outcome: MachineOutcome<M>, at source: Int, from machine: M, permitted: Bool?) throws {
        let scheduled = M.self is any ScheduledSystem.Type
        if !scheduled, case .attempt(let action) = outcome {
            if M._isInput(action) { sources[source].sawInput = true } else { sources[source].turnCount += 1 }
        }
        guard case .step(let step) = outcome else { return }
        defer { retainedSlot = 0 }
        // Silent self-loops retain their physical checker slots but have
        // no live actor turn. A published effect is a real turn even there.
        if machine.snapshot == step.successor.snapshot, step.outputs.isEmpty,
           try scheduled || saysNothing(step.successor) { return }
        let site = scheduled ? step.inside : M._isInput(step.action) ? nil : sources[source].turnCount
        if collecting {
            turns.append(.init(inside: site, slot: retainedSlot))
        } else {
            let target = intern(step.successor)
            extra.append(.init(action: step.action, target: target, permitted: permitted))
            extraReceipts[extra.count] = step.recordedReceipt()
            turns.append(.init(inside: site, slot: -extra.count))
        }
        sources[source].turns = sources[source].turns.lowerBound..<turns.count
    }
}

extension CheckerRun {
    /// Extend actor coverage only at an unvisited concrete source. A stopped
    /// prefix cannot establish settling and must never be attempted again.
    static func complete<M: LiveMachine>(_ id: Int, evidence: inout RunEvidence<M>) throws {
        if evidence.sources[id].started { return }
        evidence.begin(id)
        let machine = evidence.machine(at: id)
        try PendingSource(machine).visit { outcome in
            try evidence.observe(outcome, at: id, from: machine, permitted: nil)
            return true
        }
        evidence.close(id)
    }

    /// Reuse primary state numbers, slots and predecessors when every
    /// discovery step is actor-legal. A busy input can reach a state that
    /// no actor reaches. In that case the prefix scope really is different.
    private static func projected<M: LiveMachine>(
        from permitted: [Int], maximumStates: Int, evidence: inout RunEvidence<M>
    ) throws -> SettlingGraph<M>? {
        guard let rows = evidence.rows, rows.graph.count <= maximumStates, rows.graph.count == evidence.sources.count,
              rows.graph.initial.elementsEqual(permitted.lazy.map { $0 + 1 }),
              evidence.sources.allSatisfy(\.complete), evidence.turns.allSatisfy({ $0.slot >= 0 }) else { return nil }
        var turns = ActorTurns<M>()
        // -2 is a checker-only slot. -1 is an actor input, allowed in
        // a discovery prefix but never in an inside-only suffix.
        var labels = Array(repeating: -2, count: rows.graph.targets.count)
        for id in evidence.sources.indices {
            try Task.checkCancellation()
            if let parent = try rows.discovery.predecessor(id) {
                guard labels.indices.contains(parent.slot - 1) else { throw SettleCheckError.noWitness }
                if labels[parent.slot - 1] == -2 { return nil }
            }
            let sites = evidence.turns
            try turns.observe(id, evidence: &evidence) { position, turn, _ in
                labels[sites[position].slot - 1] = turn ?? -1
            }
        }
        return SettlingGraph(graph: rows.graph, evidence: evidence, selection: nil, turns: labels,
                             discovery: rows.discovery, counts: turns.turnCounts,
                             turnCount: turns.turns.count, leavesScope: turns.leavesScope)
    }

    static func actor<M: LiveMachine>(
        from permitted: [Int], maximumStates: Int, evidence: inout RunEvidence<M>
    ) throws -> SettlingGraph<M> {
        if let projection = try projected(from: permitted, maximumStates: maximumStates, evidence: &evidence) {
            return projection
        }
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
                                         machine: evidence.machine(at: raw), action: nil)
                }
                return nil
            }, expand: { source, probe in
                guard !probe, sources.indices.contains(source) else { throw ExplorationError.configurationMismatch }
                let raw = sources[source]
                let state = evidence.machine(at: raw)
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
        return SettlingGraph(graph: graph, evidence: evidence, selection: (sources, slots), turns: labels,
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
        let state = evidence.machine(at: id)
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
                if active == nil { active = try evidence.active(id) }
                if active == false { continue }
                guard position > 0 else { throw SettleCheckError.noWitness }
            }
            if let step = move.inside, !elsewhere.contains(step) { ownBusy = true }
        }
        // Use the physical slots again. Preserve the order of inputs and exempt
        // linked turns without constructing a second list of occurrences.
        for slot in row {
            let site = evidence.turns[slot]
            let turn: Int?
            if active == false && site.inside != nil { continue }
            if let step = site.inside {
                let number = turns[step] ?? turns.count
                turns[step] = number
                turn = number
            } else {
                if ownBusy { continue }
                turn = nil
            }
            guard let physical = evidence.move(at: slot) else {
                if turn != nil { leavesScope = true }
                continue
            }
            if turn == nil && physical.target == id { continue }
            let allowed: Bool
            if !Machine.hasActionConstraint {
                allowed = true
            } else if let seen = physical.permitted {
                allowed = seen
            } else {
                // A supplemental source has no admission observation in the primary scope.
                allowed = try state.satisfiesActionConstraint(to: evidence.machine(at: physical.target))
            }
            guard allowed, try evidence.holds(physical.target) else {
                if turn != nil { leavesScope = true }
                continue
            }
            try accept(slot, turn, physical)
        }
    }
}
