package enum CollectionError: Error, Equatable, Sendable {
    case retainedStateMismatch
    case outOfOrderAdmission
    case sourceCountMismatch
    case actionCountMismatch
    case unexpectedStopProbe
    case unknownExpansionSource
}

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
            guard let known, known == assigned.number - 1 else { throw CollectionError.retainedStateMismatch }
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
        enum Admission: Sendable {
            case checked(Bool)
            // Only a supplemental holder awaiting expansion can own a readiness prefix.
            indirect case pending(PendingSource<M>)

            init(_ source: PendingSource<M>, holds: Bool) {
                self = holds && source.hasOwner ? .pending(source) : .checked(holds)
            }
        }
        var admission: Admission?
        var started = false
        var complete = false
        var sawInput = false
        var turnCount = 0
        var turns: Range<Int> = 0..<0
        enum Activity: Sendable { case finished, quiet, busy }
        var activity: Activity?
    }

    struct Turn: Sendable {
        let action: M.Action
        let target: Int
        var permitted: Bool?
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
        let ids: [M.Identity: Int]
        let actions: [M.Action]
        let receipts: [Int: TurnReceipt]
    }

    private(set) var rows: Rows?
    private(set) var sources: [Source] = []
    private(set) var turns: [Site] = []
    private var additional: [M] = []
    private var extra: [Turn] = []
    private var extraReceipts: [Int: TurnReceipt] = [:]
    private var additionalIDs: [M.Identity: Int] = [:]
    // A concrete start or redirected destination may still need an actor row
    // even when a different representative owns its primary search slot.
    private var unassigned: [M.Identity: Source.Admission] = [:]
    private var redirected: [Int: M] = [:]
    private(set) var collecting: Bool
    private var retainedSlot = 0
    package var incomplete: Bool { collecting || sources.contains { $0.started && !$0.complete } }

    package init(retaining: Bool = false) { collecting = retaining }

    /// Reuse a collected value whenever it is its own complete identity.
    private static var projectsStoredValues: Bool {
        M.self == M.Identity.self && (M.self is any GeneratedModelMachine.Type || M.self is any ScheduledSystem.Type)
    }

    func machine(at id: Int) -> M {
        guard let rows, Self.projectsStoredValues else { return additional[id] }
        if id >= rows.values.count { return additional[id - rows.values.count] }
        guard let value = rows.values[id] as? M else {
            preconditionFailure("An actor must match its own collected state")
        }
        return value
    }

    mutating func admitted(_ machine: M, as id: Int, initial: Bool) throws {
        guard collecting else { return }
        guard id == sources.count else { throw CollectionError.outOfOrderAdmission }
        if !Self.projectsStoredValues { additional.append(machine) }
        sources.append(.init(admission: .checked(true)))
        if initial {
            unassigned[machine.snapshot] = nil
        }
    }

    mutating func retained(_ slot: Int, redirect: PendingSource<M>?) {
        guard collecting else { return }
        retainedSlot = slot
        if let redirect {
            let key = redirect.machine.snapshot
            redirected[slot] = redirect.machine
            if unassigned[key] == nil { unassigned[key] = .init(redirect, holds: true) }
        }
    }

    mutating func attach(_ rows: Rows) throws {
        guard collecting else { return }
        guard rows.graph.count == sources.count, rows.values.count == sources.count else {
            throw CollectionError.sourceCountMismatch
        }
        guard rows.actions.count == rows.graph.targets.count else { throw CollectionError.actionCountMismatch }
        self.rows = rows
        collecting = false
        // A redirect is a concrete actor arrival, never a move to the representative.
        if !redirected.isEmpty {
            for index in turns.indices {
                let site = turns[index]
                guard let actual = redirected[site.slot] else { continue }
                let target = intern(actual)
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
        unassigned.merge(other.unassigned) { first, _ in first }
        let mapped = other.sources.indices.map { intern(other.machine(at: $0)) }
        for (i, source) in other.sources.enumerated() {
            let id = mapped[i]
            guard !sources[id].started else { continue }
            if sources[id].admission == nil || source.started { sources[id].admission = source.admission }
            guard source.started else { continue }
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
            sources[id].activity = source.activity
        }
    }

    /// Share the immutable concrete index with the published graph.
    /// Only genuinely new supplemental values need additional entries.
    private func number(of key: M.Identity) -> Int? {
        rows?.ids[key] ?? additionalIDs[key]
    }

    @discardableResult
    mutating func intern(_ value: M) -> Int {
        let key = value.snapshot
        if let id = number(of: key) { return id }
        let id = sources.count
        additionalIDs[key] = id
        sources.append(.init(admission: unassigned.removeValue(forKey: key)))
        additional.append(value)
        return id
    }

    mutating func checked(_ pending: PendingSource<M>, holds: Bool, initial: Bool) {
        if collecting {
            if initial && unassigned[pending.machine.snapshot] == nil {
                unassigned[pending.machine.snapshot] = .init(pending, holds: holds)
            }
        } else {
            let id = intern(pending.machine)
            if !sources[id].started && sources[id].admission == nil {
                sources[id].admission = .init(pending, holds: holds)
            }
        }
    }

    mutating func permitted(_ machine: M) throws -> Int? {
        if case .checked(false) = unassigned[machine.snapshot] { return nil }
        let id = intern(machine)
        return try holds(id) ? id : nil
    }

    mutating func holds(_ id: Int, using arrival: PendingSource<M>? = nil) throws -> Bool {
        switch sources[id].admission {
        case .checked(let answer): return answer
        case .pending: return true
        case nil: break
        }
        let source = arrival ?? PendingSource(machine(at: id))
        let answer = try source.machine.satisfiesStateConstraint(reading: source.query)
        sources[id].admission = .init(source, holds: answer)
        return answer
    }

    mutating func begin(_ source: M, at position: Int) -> Int {
        let id = collecting ? position : intern(source)
        begin(id)
        return id
    }

    mutating func begin(_ id: Int) {
        if case .pending = sources[id].admission { sources[id].admission = .checked(true) }
        sources[id].started = true
        sources[id].turns = turns.count..<turns.count
    }

    func sawInput(at start: M) -> Bool? {
        guard let id = number(of: start.snapshot), sources[id].complete else { return nil }
        return sources[id].sawInput
    }

    mutating func close(_ id: Int) {
        sources[id].complete = true
    }

    mutating func observe(_ outcome: MachineOutcome<M>, at source: Int, from machine: M, permitted: Bool?) {
        let scheduled = M.self is any ScheduledSystem.Type
        if !scheduled, case .attempt(let action) = outcome {
            if M._isInput(action) { sources[source].sawInput = true } else { sources[source].turnCount += 1 }
        }
        guard case .step(let step) = outcome else { return }
        defer { retainedSlot = 0 }
        // A self-loop moves the actor only if this occurrence sent an output.
        // Reading effects off the arrival could pick up an earlier turn.
        guard step.movesActor(from: machine) else { return }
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

    /// The actor can require a different discovery prefix, but busy is a fact
    /// of the complete raw row, before either constraint. A stopped prefix
    /// cannot establish settling and must never be attempted again.
    mutating func activity(_ id: Int, of machine: M) throws -> (Source.Activity, PendingSource<M>?) where M: LiveMachine {
        if let result = sources[id].activity { return (result, nil) }
        var prior: PendingSource<M>?
        if !sources[id].started {
            let source: PendingSource<M>
            if case .pending(let admitted) = sources[id].admission {
                source = admitted
            } else {
                source = PendingSource(machine)
            }
            begin(id)
            if M.hasActionConstraint { prior = source }
            try source.visit(keepingReadiness: prior != nil) { outcome in
                observe(outcome, at: id, from: machine, permitted: nil)
                return true
            }
            close(id)
        }
        guard sources[id].complete else { throw SettleCheckError.incomplete }
        let layout = (machine as? any ScheduledSystem)?.layout
        if let layout { sources[id].turnCount = layout.count }
        var result = Source.Activity.quiet
        var checkProcess = layout == nil && M.hasProcess
        for slot in sources[id].turns {
            guard let step = turns[slot].inside else { continue }
            if checkProcess {
                if try !machine._hasUnfinishedProcess {
                    result = .finished
                    break
                }
                checkProcess = false
            }
            if layout == nil && step <= 0 { throw SettleCheckError.noWitness }
            if layout?.exempt.contains(step) != true { result = .busy }
        }
        sources[id].activity = result
        return (result, prior)
    }

    /// The primary graph already records admission. Resolve a supplemental
    /// occurrence only when eligible and keep the answer on that same slot.
    mutating func allows(_ move: Turn, at position: Int, from id: Int, reading prior: PendingSource<M>?) throws -> Bool {
        guard M.hasActionConstraint else { return try holds(move.target) }
        if let answer = move.permitted { return try answer && holds(move.target) }
        let slot = turns[position].slot
        guard slot < 0 else { throw SettleCheckError.noWitness }
        let arrival: PendingSource<M>
        if move.target == id, let prior {
            arrival = prior
        } else if case .pending(let pending) = sources[move.target].admission {
            arrival = pending
        } else {
            arrival = PendingSource(machine(at: move.target))
        }
        let answer = try machine(at: id).satisfiesActionConstraint(to: arrival.machine, reading: arrival.query(from: prior))
        extra[-slot - 1].permitted = answer
        return try answer && holds(move.target, using: arrival)
    }
}

extension CheckerRun {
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
            let state = evidence.machine(at: id)
            try turns.observe(id, from: state, evidence: &evidence) { position, turn, _ in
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
                    try discovery.append(id: id, source: nil, slot: 0, occurrence: id)
                }
                return nil
            }, expand: { source, probe in
                guard !probe else { throw CollectionError.unexpectedStopProbe }
                guard sources.indices.contains(source) else { throw CollectionError.unknownExpansionSource }
                let raw = sources[source]
                let state = evidence.machine(at: raw)
                try turns.observe(raw, from: state, evidence: &evidence) { position, turn, move in
                    let before = sources.count
                    let id = try collector.admit(move.target, key: move.target, states: &sources, index: &index)
                    slots.append(position)
                    labels.append(turn ?? -1)
                    let slot = slots.count
                    try topology.append(from: source + 1, to: id + 1, slot: slot)
                    if id == before {
                        try discovery.append(id: id, source: source, slot: slot, occurrence: slot)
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

/// The actor accepts an input only at a quiet boundary.
private struct ActorTurns<Machine: LiveMachine> {
    var turns: [Int: Int] = [:]
    var turnCounts: [Int] = []
    var leavesScope = false

    mutating func observe(_ id: Int, from state: Machine, evidence: inout RunEvidence<Machine>,
                          _ accept: (Int, Int?, RunEvidence<Machine>.Turn) throws -> Void) throws {
        let (activity, prior) = try evidence.activity(id, of: state)
        turnCounts.append(evidence.sources[id].turnCount)
        for slot in evidence.sources[id].turns {
            let site = evidence.turns[slot]
            let turn: Int?
            if activity == .finished && site.inside != nil { continue }
            if let step = site.inside {
                let number = turns[step] ?? turns.count
                turns[step] = number
                turn = number
            } else {
                if activity == .busy { continue }
                turn = nil
            }
            guard let physical = evidence.move(at: slot) else {
                if turn != nil { leavesScope = true }
                continue
            }
            if turn == nil && physical.target == id { continue }
            guard try evidence.allows(physical, at: slot, from: id, reading: prior) else {
                if turn != nil { leavesScope = true }
                continue
            }
            try accept(slot, turn, physical)
        }
    }
}
