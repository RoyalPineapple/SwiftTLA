// The composed Checker's outer edge, run in the library: it feeds `Checker` (Sources/EngineModels) a model's states
// and answers, as Scratch/Composed's side-by-side comparison did. `#check` does not call it yet.

struct ComposedRefusal: Error, CustomStringConvertible {
    let action: String
    var description: String { "the composed Checker refused \(action)" }
}

/// The outer edge of the composed `Checker`: it runs the author's model, keeps the states and the seen table, and
/// answers the Checker's questions. It decides nothing.
///
/// [scaffolding] This side reads a model through its generated `StateMachine`, which reaches models with members
/// through the system machine. It stays only for the side-by-side comparison with today's checker; the side that reads
/// the author's struct through `LinkedComposition` replaces it, and then it is deleted.
package struct ComposedCheck<Machine: StateMachine> {
    typealias Output = Checker.Machine.Output
    package var stored: [Machine] = []
    package var ids: [AnyHashable: Int] = [:]
    /// The same, by snapshot, when there is no view: a typed key skips AnyHashable's boxing and dynamic compare.
    package var snapshotIDs: [Machine.Snapshot: Int] = [:]
    package var levels: [Int] = []
    package var edges = 0
    package var sends = 0
    package var confirms = 0
    package var verdict: String?
    package var trace: [Machine.Snapshot] = []
    package var violated: [Machine.Property] = []
    /// What exploring found: each finding's arrival and the invariants it broke, each one's trace to its arrival,
    /// and the trace to each stop reported.
    package var findings: Findings?
    package var findingArrivals: [Machine.Snapshot] = []
    package var findingClaims: [[Machine.Property]] = []
    package var findingTraces: [Int: [Machine.Snapshot]] = [:]
    package var stopTraces: [Int: [Machine.Snapshot]] = [:]
    /// The same paths as state numbers, from a start, for the report's steps: a finding's ends before its arrival.
    package var findingPaths: [Int: [Int]] = [:]
    package var stopPaths: [Int: [Int]] = [:]
    /// The state each stored state was first reached from, 0 for a start, so a met goal has a shortest path.
    /// [dent] The Checker's PathSearch should give a goal's path, as it gives a finding's.
    package var parents: [Int] = []
    /// For each goal some arrival met first: the path to the state it was reached from, and the arrival.
    package var goalWitnesses: [Machine.Property: (path: [Int], arrival: Machine.Snapshot)] = [:]
    /// Every invariant some finding broke.
    package var broken: Set<Machine.Property> { Set(findingClaims.joined()) }
    /// The goals some state met, and whether the search went through every state.
    package var goals: GoalReport?
    /// Each temporal claim's result, once the graph is judged.
    package var temporal: [Machine.Property: TemporalStatus] = [:]
    /// For each broken temporal claim with a behavior inside the graph: the path, then the loop (empty for a broken
    /// `always` outside any conditional).
    package var temporalTraces: [Machine.Property: Trace] = [:]
    /// The graph the temporal claims were judged on.
    package var temporalGraph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])

    /// `identify` gives a state's identity under the check's view, at a level; without one, a state is its snapshot.
    /// `freeze` names the fields a global freeze watches and the value that freezes them.
    package init(_ initial: [Machine], properties: Set<Machine.Property>, budget: Int, checkDeadlock: Bool,
                 identify: ((Machine, Int) throws -> AnyHashable)? = nil, freeze: GlobalFreeze? = nil,
                 fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil) throws {
        func identity(_ machine: Machine, atLevel level: Int) throws -> AnyHashable {
            try identify?(machine, level) ?? AnyHashable(machine.snapshot)
        }
        let watched = try (freeze?.fields ?? []).map { field in
            guard let token = TLAStateProjection.Token(validating: field.formalName) else {
                throw ComposedRefusal(action: "freeze field \(field.formalName)")
            }
            return token
        }
        /// For each watched field, whether the move changes it and whether it now holds the freeze's goal.
        func freezeFields(from source: Machine?, to target: Machine) throws -> (changed: FieldSet, containsGoal: FieldSet) {
            guard let freeze, !watched.isEmpty else { return (FieldSet(members: []), FieldSet(members: [])) }
            let after = try target.formalProjection(of: target.snapshot)
            let before = try source.map { try $0.formalProjection(of: $0.snapshot) }
            let changed = watched.map { token in before.map { $0.value(for: token) != after.value(for: token) } ?? false }
            let containsGoal = try watched.map { token in
                guard case .function(let values) = after.value(for: token) else {
                    throw ComposedRefusal(action: "freeze field is not a function")
                }
                return values.values.contains(.int(freeze.goal))
            }
            return (FieldSet(members: changed), FieldSet(members: containsGoal))
        }
        func stops(_ machine: Machine, hasSuccessor: Bool) throws -> Bool {
            try checkDeadlock && machine._isStopped(hasSuccessor: hasSuccessor)
        }
        let conditions = try initial.first?.temporalProperties(checking: properties) ?? [:]
        // Refinement claims are judged with the temporal claims, from the facts the model's mapping gives.
        let refinementClaims = Set(Machine.refinementProperties).intersection(properties)
        let temporalOrder = Machine.Property.allCases.filter { conditions[$0] != nil || refinementClaims.contains($0) }
        var refinements: [Machine.Property: Result<RefinementFacts<Machine>.Claim, any Error>] = [:]
        let temporalClaims = temporalOrder.count
        let promises = try fairness ?? initial.first?.fairnessConditions() ?? []
        // Moves in graph order, by the action that made them.
        var moveActions: [Machine.Action] = []
        // Claims whose `always` part an arrival outside the graph broke.
        var brokenOutside: Set<Machine.Property> = []
        // Refinement claims whose mapping failed on an arrival outside the graph.
        var refinementsUnknown: Set<Machine.Property> = []
        func holds(_ predicate: @Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool) throws -> StateSet {
            StateSet(members: try stored.map { try predicate($0.snapshot, $0.snapshot) })
        }
        /// The claim's parts over `graph`, the whole claim first, each part before its own parts.
        func parts(of condition: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>,
                   over graph: StateGraph, into list: inout [TemporalPart]) throws -> Int {
            let index = list.count
            let none = StateSet(members: stored.map { _ in false })
            let all = StateSet(members: stored.map { _ in true })
            list.append(TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: []))
            let part: TemporalPart
            switch condition {
            case .always(let predicate):
                let steps = try (1..<graph.count + 1).flatMap { source in
                    try (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                        try predicate(stored[source - 1].snapshot, stored[graph.targets[edge] - 1].snapshot)
                    }
                }
                part = TemporalPart(kind: .always, holds: try holds(predicate), trigger: none, steps: steps, parts: [])
            case .eventually(let goal):
                part = TemporalPart(kind: .eventually, holds: try holds(goal), trigger: none, steps: [], parts: [])
            case .alwaysEventually(let goal):
                part = TemporalPart(kind: .alwaysEventually, holds: try holds(goal), trigger: none, steps: [], parts: [])
            case .eventuallyAlways(let goal):
                part = TemporalPart(kind: .eventuallyAlways, holds: try holds(goal), trigger: none, steps: [], parts: [])
            case .leadsTo(let trigger, let goal):
                part = TemporalPart(kind: .leadsTo, holds: try holds(goal), trigger: try holds(trigger), steps: [], parts: [])
            case .eventuallyIfEver(let trigger, let goal):
                part = TemporalPart(kind: .eventuallyIfEver, holds: try holds(goal), trigger: try holds(trigger),
                                    steps: [], parts: [])
            case .all(let conditions):
                let inner = try conditions.map { try parts(of: $0, over: graph, into: &list) }
                part = TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: inner)
            case .conditional(let predicate, let yes, let no):
                let inner = [try parts(of: yes, over: graph, into: &list), try parts(of: no, over: graph, into: &list)]
                part = TemporalPart(kind: .conditional, holds: try holds(predicate), trigger: none, steps: [], parts: inner)
            }
            list[index] = part
            return index
        }
        var explored = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
        // Today's checker looks for a shorter stop only in linked models with deadlock checked and no freeze.
        let shorterStops = checkDeadlock && freeze == nil && Machine.self is any LinkedProvider.Type
        // An arrival and the action that made it (none for an initial state).
        var arrivalActions: [Machine.Action?] = []
        var currentAction: Machine.Action?
        var pending: [Output] = []
        var arrivals: [Machine] = []
        var current: Machine?
        var level = 1
        var expanding = 0
        var lastViolation: [Machine.Property] = []
        let invariantOrder = Machine.invariantProperties
        var lastArrival: Machine.Snapshot?
        var model = Checker(budget: budget, goals: Machine.reachabilityProperties.count,
                                     invariants: invariantOrder.count, usesView: identify != nil,
                                     frozenFields: watched.count, shorterStops: shorterStops,
                                     temporalClaims: temporalClaims)
        // The turns that can run, listed into one buffer that every poll reuses.
        var turns: [Checker._Turn] = []
        func send(_ action: Checker.Machine.Action) throws {
            sends += 1
            try ComposedDrive.send(action, to: &model, turns: &turns, said: &pending)
        }
        func nextArrival() throws {
            if arrivals.isEmpty {
                current = nil
                if expanding == 0 {
                    try send(.initialsDone)
                } else {
                    // Which answer counts depends on whether a move survived the freeze, which the Checker decides.
                    let source = stored[expanding - 1]
                    let withMoves = try stops(source, hasSuccessor: true)
                    let without = try stops(source, hasSuccessor: false)
                    try send(.expanded(stoppedWithMoves: withMoves, stoppedWithout: without))
                }
            } else {
                current = arrivals.removeFirst()
                currentAction = arrivalActions.removeFirst()
                var permitted = true
                let source = expanding > 0 ? stored[expanding - 1] : nil
                if let source {
                    var context = CheckingContext(registers: try source.initialCheckingRegisters())
                    permitted = try source.satisfiesActionConstraint(to: current!, checking: &context)
                }
                let fields = try freezeFields(from: source, to: current!)
                try send(.arrive(changed: fields.changed, containsGoal: fields.containsGoal, permitted: permitted))
            }
        }
        var searchingLoops = false
        try send(.start)
        while !pending.isEmpty || (verdict == nil && searchingLoops) {
            // [dent] The temporal check's loop search takes turns only when sent.
            if pending.isEmpty {
                try send(.searchLoops)
                continue
            }
            let output = pending.removeFirst()
            if case .verdict(_, let report) = output { goals = report }
            switch output {
            case .initialStates:
                arrivals = initial
                arrivalActions = initial.map { _ in nil }
                try nextArrival()
            case .expand(let id):
                let state = id.number
                expanding = state
                level = levels[state - 1] + 1
                let successors = try stored[state - 1].successors()
                arrivals = successors.map { $0.machine }
                arrivalActions = successors.map { $0.action }
                try nextArrival()
            case .checkConstraint: try send(.constraint(holds: try current!.satisfiesStateConstraint()))
            case .lookUpIdentity:
                // A view can make the arrival the same state as one stored with a different snapshot: it moved.
                let seen = identify == nil ? snapshotIDs[current!.snapshot] ?? 0
                    : ids[try identity(current!, atLevel: level)] ?? 0
                try send(.identity(seen: seen, moved: seen > 0 && stored[seen - 1].snapshot != current!.snapshot))
            case .probeTemporal, .temporal:
                // An arrival the graph will not keep: its `always` parts are checked here, at the state and on the move.
                let source = expanding > 0 ? stored[expanding - 1] : nil
                if !refinementClaims.isEmpty {
                    // A refinement claim is broken by the arrival when it starts or steps outside the abstract model.
                    let facts = RefinementFacts<Machine>(
                        states: (source.map { [$0.snapshot] } ?? []) + [current!.snapshot],
                        initial: source == nil ? [0] : [], moves: source == nil ? [] : [(source: 0, target: 1)])
                    try current!._visitRefinements(checking: refinementClaims, facts)
                    for (property, result) in facts.claims {
                        switch result {
                        case .success(let claim):
                            if claim.starts.contains(false) || claim.steps.contains(false) {
                                brokenOutside.insert(property)
                            }
                        case .failure: refinementsUnknown.insert(property)
                        }
                    }
                }
                for property in temporalOrder where !brokenOutside.contains(property) && conditions[property] != nil {
                    let broken = try conditions[property]!.safetyPredicates.contains { predicate in
                        try !predicate(current!.snapshot, current!.snapshot)
                            || (source != nil && !predicate(source!.snapshot, current!.snapshot))
                    }
                    if broken { brokenOutside.insert(property) }
                }
                try send(.probed)
            case .fairness(let graph):
                explored = graph
                temporalGraph = graph
                searchingLoops = true
                let count = promises.count
                var takes = Array(repeating: false, count: graph.targets.count * count)
                var enabled = Array(repeating: false, count: graph.count * count)
                for source in 1..<graph.count + 1 {
                    let from = stored[source - 1]
                    for edge in graph.offsets[source - 1]..<graph.offsets[source] {
                        let to = stored[graph.targets[edge] - 1]
                        for promise in 0..<count where promises[promise].matches(moveActions[edge]) {
                            takes[edge * count + promise] = try promises[promise].changes?(from.snapshot, to.snapshot)
                                ?? (from.snapshot != to.snapshot)
                        }
                    }
                    for (action, to) in try from.successors() {
                        for promise in 0..<count where promises[promise].matches(action) {
                            if try promises[promise].changes?(from.snapshot, to.snapshot) ?? (from.snapshot != to.snapshot) {
                                enabled[(source - 1) * count + promise] = true
                            }
                        }
                    }
                }
                if !refinementClaims.isEmpty {
                    let facts = RefinementFacts<Machine>(
                        states: stored.map(\.snapshot), initial: graph.initial.map { $0 - 1 },
                        moves: (1..<graph.count + 1).flatMap { source in
                            (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                                (source: source - 1, target: graph.targets[edge] - 1)
                            }
                        })
                    try stored[0]._visitRefinements(checking: refinementClaims, facts)
                    refinements = facts.claims
                }
                try send(.promised(fairness: Fairness(strong: promises.map(\.isStrong), takes: takes, enabled: enabled)))
            case .temporalClaim(let number):
                let property = temporalOrder[number.number - 1]
                let none = StateSet(members: stored.map { _ in false })
                let all = StateSet(members: stored.map { _ in true })
                switch refinements[property] {
                case .success(let facts):
                    // Every behavior maps to one of the abstract model: an `always` part for its starts and steps, and
                    // a fairness part for each of its promises.
                    let promises = facts.promises.map { promise in
                        TemporalPart(kind: promise.strong ? .strongFairness : .weakFairness,
                                     holds: StateSet(members: promise.enabled.map { !$0 }), trigger: none,
                                     steps: promise.takes, parts: [])
                    }
                    let steps = TemporalPart(kind: .always, holds: StateSet(members: facts.starts), trigger: none,
                                             steps: facts.steps, parts: [])
                    try send(.answered(claim: TemporalClaim(
                        parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [],
                                             parts: Array(1..<promises.count + 2)), steps] + promises,
                        settled: brokenOutside.contains(property) ? .violated
                            : refinementsUnknown.contains(property) ? .unavailable : .none)))
                case .failure:
                    try send(.answered(claim: TemporalClaim(
                        parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: [])],
                        settled: .unavailable)))
                case nil:
                    guard let condition = conditions[property] else {
                        // A refinement claim its visitor gave no facts for: not decided.
                        try send(.answered(claim: TemporalClaim(
                            parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: [])],
                            settled: .unavailable)))
                        break
                    }
                    var list: [TemporalPart] = []
                    _ = try parts(of: condition, over: explored, into: &list)
                    try send(.answered(claim: TemporalClaim(parts: list,
                                                            settled: brokenOutside.contains(property) ? .violated : .none)))
                }
            case .temporalVerdict(let claim, let status, let trace):
                temporal[temporalOrder[claim.number - 1]] = status
                if status == .violated && !trace.path.isEmpty {
                    temporalTraces[temporalOrder[claim.number - 1]] = trace
                }
            case .reachability:
                let met = try current!.matchedReachabilityProperties(checking: properties)
                for property in met where goalWitnesses[property] == nil {
                    goalWitnesses[property] = (path(to: expanding), current!.snapshot)
                }
                try send(.observedGoals(found: GoalSet(members: Machine.reachabilityProperties.map(met.contains))))
            case .invariants:
                lastViolation = try current!.violatedInvariants(checking: properties, atLevel: level)
                lastArrival = current!.snapshot
                try send(.safety(broken: InvariantSet(members: invariantOrder.map(lastViolation.contains))))
            case .found:
                // Said after the arrival's fate, so the arrival is the one whose invariants were asked last.
                findingArrivals.append(lastArrival!)
                findingClaims.append(lastViolation)
            case .findings(let found):
                findings = found
                // A finding at an initial arrival has no path: its trace is the arrival alone.
                for number in 1..<found.sources.count + 1 where found.sources[number - 1] == 0 {
                    findingTraces[number] = [findingArrivals[number - 1]]
                    findingPaths[number] = []
                }
            case .finding(let number, let path):
                findingTraces[number] = path.path.map { stored[$0 - 1].snapshot } + [findingArrivals[number - 1]]
                findingPaths[number] = path.path
            case .stopped(let at, let path):
                stopTraces[at.number] = path.path.map { stored[$0 - 1].snapshot }
                stopPaths[at.number] = path.path
            case .admitted(let id):
                let state = id.number
                stored.append(current!)
                parents.append(expanding)
                if identify == nil {
                    snapshotIDs[current!.snapshot] = state
                } else {
                    ids[try identity(current!, atLevel: level)] = state
                }
                levels.append(level)
                if expanding > 0 {
                    edges += 1
                    moveActions.append(currentAction!)
                }
                try nextArrival()
            case .retained:
                if expanding > 0 {
                    edges += 1
                    moveActions.append(currentAction!)
                }
                try nextArrival()
            case .skipped: try nextArrival()
            case .confirm(let from, let to):
                confirms += 1
                let target = stored[to.number - 1].snapshot
                try send(.stepped(taken: try stored[from.number - 1].successors().contains {
                    $0.machine.snapshot == target
                }))
            case .verdict(.broken, _) where findings!.lead == 0 && findings!.leadStop == 0:
                // Nothing the search found: a temporal claim broke, and carries its own behavior.
                verdict = "temporal broken"
            case .verdict(.broken, _) where findings!.lead == 0:
                verdict = "deadlock"
                trace = stopTraces[findings!.leadStop]!
            case .verdict(.broken, _):
                verdict = "broken"
                trace = findingTraces[findings!.lead]!
                violated = findingClaims[findings!.lead - 1]
            case .verdict(.holds, _): verdict = "holds"
            case .verdict(.undecided, _): verdict = "undecided"
            case .noInitialStates: verdict = "no initial states"
            case .checkerBug: verdict = "checker bug"
            }
        }
    }

    /// The states from a start to `state`, by number, along the way each was first reached. Empty for 0.
    package func path(to state: Int) -> [Int] {
        var path: [Int] = []
        var at = state
        while at > 0 {
            path.append(at)
            at = parents[at - 1]
        }
        return path.reversed()
    }

    /// The states along `path`, then `arrival` when there is one, each with the move into it: nil for the start, and
    /// for a step that stays where it is.
    package func steps(_ path: [Int], then arrival: Machine.Snapshot? = nil) throws
        -> [(action: Machine.Action?, state: Machine.Snapshot)] {
        var steps: [(action: Machine.Action?, state: Machine.Snapshot)] = []
        var previous: Machine?
        let machines: [Machine?] = path.map { stored[$0 - 1] } + (arrival == nil ? [] : [nil])
        for (index, machine) in machines.enumerated() {
            let state = machine?.snapshot ?? arrival!
            var action: Machine.Action?
            if let from = previous, from.snapshot != state {
                guard let move = try from.successors().first(where: { $0.machine.snapshot == state }) else {
                    throw ComposedRefusal(action: "a path with no move from \(from.snapshot) to \(state) at \(index)")
                }
                action = move.action
            }
            steps.append((action, state))
            previous = machine
        }
        return steps
    }
}

/// Drives the Checker's struct in place, as an actor of the one runtime would: apply the input, then take turns until
/// none runs. The struct is passed `inout`, so listing its turns reads it where it is instead of copying it out of the
/// closure's box.
enum ComposedDrive {
    static func send(_ action: Checker.Machine.Action, to model: inout Checker,
                     turns: inout [Checker._Turn], said: inout [Checker.Machine.Output]) throws {
        guard model._applyBeyondCheckedSizes(action) else { throw ComposedRefusal(action: "\(action)") }
        said += model._said
        model._said.removeAll(keepingCapacity: true)
        var taken = 0
        while takeTurn(&model, turns: &turns) {
            said += model._said
            model._said.removeAll(keepingCapacity: true)
            taken += 1
            if taken > 1_000_000_000 { fatalError("after \(action), turns never stop: \(turns)") }
        }
    }

    /// Takes the first turn that runs; false when none does.
    private static func takeTurn(_ model: inout Checker, turns: inout [Checker._Turn]) -> Bool {
        turns.removeAll(keepingCapacity: true)
        model._turns { turns.append($0) }
        for turn in turns where model._take(turn) { return true }
        return false
    }
}
