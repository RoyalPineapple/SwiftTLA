/// A model as the composed Checker's outer edge reads it through its generated `StateMachine`: states are machines,
/// moves are actions, claims are the machine's properties.
///
/// [scaffolding] This side reaches models with members through the system machine. It stays only for the side-by-side
/// comparison with today's checker; `CompositionSide`, which reads the author's struct, replaces it, and then it is
/// deleted with what only it uses.
package struct MachineSide<Machine: StateMachine>: ComposedSide {
    /// A state's identity: its snapshot, or its value under the check's view.
    package enum Key: Hashable {
        case snapshot(Machine.Snapshot)
        case view(AnyHashable)
    }

    package let starts: [Machine]
    let properties: Set<Machine.Property>
    let checkDeadlock: Bool
    let identify: ((Machine, Int) throws -> AnyHashable)?
    let freeze: GlobalFreeze?
    let watched: [TLAStateProjection.Token]
    let conditions: [Machine.Property: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>]
    let refinementClaims: Set<Machine.Property>
    package let temporalClaims: [Machine.Property]
    package let promises: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    /// Claims whose `always` part an arrival outside the graph broke.
    var brokenOutside: Set<Machine.Property> = []
    /// Refinement claims whose mapping failed on an arrival outside the graph.
    var refinementsUnknown: Set<Machine.Property> = []
    var refinements: [Machine.Property: Result<RefinementFacts<Machine>.Claim, any Error>] = [:]

    /// `identify` gives a state's identity under the check's view, at a level; without one, a state is its snapshot.
    /// `freeze` names the fields a global freeze watches and the value that freezes them.
    package init(_ initial: [Machine], properties: Set<Machine.Property>, checkDeadlock: Bool,
                 identify: ((Machine, Int) throws -> AnyHashable)? = nil, freeze: GlobalFreeze? = nil,
                 fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil) throws {
        starts = initial
        self.properties = properties
        self.checkDeadlock = checkDeadlock
        self.identify = identify
        self.freeze = freeze
        watched = try (freeze?.fields ?? []).map { field in
            guard let token = TLAStateProjection.Token(validating: field.formalName) else {
                throw ComposedRefusal(action: "freeze field \(field.formalName)")
            }
            return token
        }
        let conditions = try initial.first?.temporalProperties(checking: properties) ?? [:]
        // Refinement claims are judged with the temporal claims, from the facts the model's mapping gives.
        let refinementClaims = Set(Machine.refinementProperties).intersection(properties)
        self.conditions = conditions
        self.refinementClaims = refinementClaims
        temporalClaims = Machine.Property.allCases.filter { conditions[$0] != nil || refinementClaims.contains($0) }
        promises = try fairness ?? initial.first?.fairnessConditions() ?? []
    }

    package func key(of state: Machine, atLevel level: Int) throws -> Key {
        guard let identify else { return .snapshot(state.snapshot) }
        return .view(try identify(state, level))
    }

    package func same(_ one: Machine, _ other: Machine) -> Bool { one.snapshot == other.snapshot }

    package func moves(from state: Machine) throws -> [(move: Machine.Action, to: Machine)] {
        try state.successors().map { ($0.action, $0.machine) }
    }

    package func constraintHolds(at state: Machine) throws -> Bool { try state.satisfiesStateConstraint() }

    package func permitted(from source: Machine, to target: Machine) throws -> Bool {
        var context = CheckingContext(registers: try source.initialCheckingRegisters())
        return try source.satisfiesActionConstraint(to: target, checking: &context)
    }

    package func stopped(_ state: Machine, hasMove: Bool) throws -> Bool {
        try checkDeadlock && state._isStopped(hasSuccessor: hasMove)
    }

    package var invariants: [Machine.Property] { Machine.invariantProperties }
    package var goals: [Machine.Property] { Machine.reachabilityProperties }

    package func broken(at state: Machine, atLevel level: Int) throws -> [Machine.Property] {
        try state.violatedInvariants(checking: properties, atLevel: level)
    }

    package func met(at state: Machine) throws -> Set<Machine.Property> {
        Set(try state.matchedReachabilityProperties(checking: properties))
    }

    package var usesView: Bool { identify != nil }
    // Today's checker looks for a shorter stop only in linked models with deadlock checked and no freeze.
    package var shorterStops: Bool { checkDeadlock && freeze == nil && Machine.self is any LinkedProvider.Type }
    package var frozenFields: Int { watched.count }

    /// For each watched field, whether the move changes it and whether it now holds the freeze's goal.
    package func freezeFields(from source: Machine?, to target: Machine) throws -> (changed: FieldSet, containsGoal: FieldSet) {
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

    /// An arrival the graph will not keep: its `always` parts are checked here, at the state and on the move.
    package mutating func probe(from source: Machine?, to arrival: Machine) throws {
        if !refinementClaims.isEmpty {
            // A refinement claim is broken by the arrival when it starts or steps outside the abstract model.
            let facts = RefinementFacts<Machine>(
                states: (source.map { [$0.snapshot] } ?? []) + [arrival.snapshot],
                initial: source == nil ? [0] : [], moves: source == nil ? [] : [(source: 0, target: 1)])
            try arrival._visitRefinements(checking: refinementClaims, facts)
            for (property, result) in facts.claims {
                switch result {
                case .success(let claim):
                    if claim.starts.contains(false) || claim.steps.contains(false) { brokenOutside.insert(property) }
                case .failure: refinementsUnknown.insert(property)
                }
            }
        }
        for property in temporalClaims where !brokenOutside.contains(property) && conditions[property] != nil {
            let broken = try conditions[property]!.safetyPredicates.contains { predicate in
                try !predicate(arrival.snapshot, arrival.snapshot)
                    || (source != nil && !predicate(source!.snapshot, arrival.snapshot))
            }
            if broken { brokenOutside.insert(property) }
        }
    }

    package mutating func promises(over graph: StateGraph, states: [Machine], moves: [Machine.Action]) throws -> Fairness {
        let count = promises.count
        var takes = Array(repeating: false, count: graph.targets.count * count)
        var enabled = Array(repeating: false, count: graph.count * count)
        for source in 1..<graph.count + 1 {
            let from = states[source - 1]
            for edge in graph.offsets[source - 1]..<graph.offsets[source] {
                let to = states[graph.targets[edge] - 1]
                for promise in 0..<count where promises[promise].matches(moves[edge]) {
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
                states: states.map(\.snapshot), initial: graph.initial.map { $0 - 1 },
                moves: (1..<graph.count + 1).flatMap { source in
                    (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                        (source: source - 1, target: graph.targets[edge] - 1)
                    }
                })
            try states[0]._visitRefinements(checking: refinementClaims, facts)
            refinements = facts.claims
        }
        return Fairness(strong: promises.map(\.isStrong), takes: takes, enabled: enabled)
    }

    package func claim(_ property: Machine.Property, over graph: StateGraph, states: [Machine]) throws -> TemporalClaim {
        let none = StateSet(members: states.map { _ in false })
        let all = StateSet(members: states.map { _ in true })
        let undecided = TemporalClaim(parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [],
                                                           parts: [])], settled: .unavailable)
        switch refinements[property] {
        case .success(let facts):
            // Every behavior maps to one of the abstract model: an `always` part for its starts and steps, and a
            // fairness part for each of its promises.
            let promises = facts.promises.map { promise in
                TemporalPart(kind: promise.strong ? .strongFairness : .weakFairness,
                             holds: StateSet(members: promise.enabled.map { !$0 }), trigger: none, steps: promise.takes,
                             parts: [])
            }
            let steps = TemporalPart(kind: .always, holds: StateSet(members: facts.starts), trigger: none,
                                     steps: facts.steps, parts: [])
            return TemporalClaim(
                parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [],
                                     parts: Array(1..<promises.count + 2)), steps] + promises,
                settled: brokenOutside.contains(property) ? .violated
                    : refinementsUnknown.contains(property) ? .unavailable : .none)
        case .failure:
            return undecided
        case nil:
            // A refinement claim its visitor gave no facts for: not decided.
            guard let condition = conditions[property] else { return undecided }
            var list: [TemporalPart] = []
            _ = try parts(of: condition, over: graph, states: states, into: &list)
            return TemporalClaim(parts: list, settled: brokenOutside.contains(property) ? .violated : .none)
        }
    }

    /// The claim's parts over `graph`, the whole claim first, each part before its own parts.
    private func parts(of condition: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>,
                       over graph: StateGraph, states: [Machine], into list: inout [TemporalPart]) throws -> Int {
        func holds(_ predicate: @Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool) throws -> StateSet {
            StateSet(members: try states.map { try predicate($0.snapshot, $0.snapshot) })
        }
        let index = list.count
        let none = StateSet(members: states.map { _ in false })
        let all = StateSet(members: states.map { _ in true })
        list.append(TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: []))
        let part: TemporalPart
        switch condition {
        case .always(let predicate):
            let steps = try (1..<graph.count + 1).flatMap { source in
                try (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                    try predicate(states[source - 1].snapshot, states[graph.targets[edge] - 1].snapshot)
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
            part = TemporalPart(kind: .eventuallyIfEver, holds: try holds(goal), trigger: try holds(trigger), steps: [],
                                parts: [])
        case .all(let conditions):
            let inner = try conditions.map { try parts(of: $0, over: graph, states: states, into: &list) }
            part = TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: inner)
        case .conditional(let predicate, let yes, let no):
            let inner = [try parts(of: yes, over: graph, states: states, into: &list),
                         try parts(of: no, over: graph, states: states, into: &list)]
            part = TemporalPart(kind: .conditional, holds: try holds(predicate), trigger: none, steps: [], parts: inner)
        }
        list[index] = part
        return index
    }
}

extension ComposedCheck {
    /// A check of a model through its generated `StateMachine`, as `MachineSide` reads it.
    package init<Machine: StateMachine>(_ initial: [Machine], properties: Set<Machine.Property>, budget: Int,
                                        checkDeadlock: Bool, identify: ((Machine, Int) throws -> AnyHashable)? = nil,
                                        freeze: GlobalFreeze? = nil,
                                        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil)
        throws where Side == MachineSide<Machine> {
        try self.init(MachineSide(initial, properties: properties, checkDeadlock: checkDeadlock, identify: identify,
                                  freeze: freeze, fairness: fairness), budget: budget)
    }
}
