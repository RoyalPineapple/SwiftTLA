/// The composed Checker drives the author's Swift values through the composer.
/// `LinkedComposition` runs each step in place on a copy (`_take`, `_apply`). No second state type
/// and no system machine. Claims are named by where their model sits: `Holder.lamp.neverLit`.
///
/// Temporal claims are judged under the fairness the author marks (`_LinkedComposable._linkedFairness`). A model
/// whose marks the macro can't write yet has its temporal claims left undecided, never judged without them.
///
/// Comparisons here use concrete states. The typed validation visitor supplies views and global freeze for `#check`.
package struct CompositionSide: ComposedSide {
    let composition: LinkedComposition
    let checkDeadlock: Bool
    private(set) var claims: [LinkedSystemClaim]
    private var swaps: ValueSymmetryGroup?
    /// Reuse delivery attempts from the mailbox checks when this state is expanded.
    private var waiting: [LinkedState: Expansion] = [:]
    /// Record enabledness before constraints discard any moves. One row per expanded state in BFS order.
    private var enabledRows: [Set<LinkedFairnessCondition>] = []
    private var observed: Set<LinkedFairnessCondition> = []
    /// Every start that passes its assumptions, in enumeration order.
    package let starts: [LinkedState]
    package private(set) var invariants: [String]
    package private(set) var goals: [String]
    package private(set) var temporalClaims: [String]
    /// The fairness conditions the graph's moves fall under, sorted by name, once the graph is judged.
    package private(set) var conditions: [LinkedFairnessCondition] = []

    /// The composition of `top`, which takes `inputs` from outside. Nil while some member is one the composer cannot
    /// read yet.
    package init?<Top: _LinkedComposable>(_ top: Top, inputs: [Top._Input], checkDeadlock: Bool) {
        guard let composition = LinkedComposition(composing: top, inputs: inputs) else { return nil }
        self.init(composition, checkDeadlock: checkDeadlock)
    }

    /// Each `#anyOf` choice supplies a complete value, including linked members. Keep a single set of routes and
    /// copy numbers for the search. Read the other starts' values through their declarations in the same order.
    fileprivate init?<Top: _LinkedComposable, Machine: StateMachine>(
        checking top: Top, from machines: [Machine], checkDeadlock: Bool
    ) throws {
        func wired(_ model: Top) throws -> LinkedComposition? {
            var inputs: [Top._Input] = []
            try model._visitLinkedInputs { inputs.append($0) }
            return LinkedComposition(composing: model, inputs: inputs)
        }
        guard let composition = try wired(top) else { return nil }
        var initial = [composition.initial]
        for machine in machines.dropFirst() {
            guard machine.hasSameConfiguration(as: machines[0]) else { throw ExplorationError.configurationMismatch }
            guard let member = machine as? any SystemMemberMachine,
                  let model = try member._systemModel() as? Top, let other = try wired(model) else { return nil }
            guard composition.sharesWiring(with: other) else {
                throw ComposedRefusal(action: "initial states with different wiring or input domains")
            }
            initial.append(composition.initial(values: other.members.map(\.initial)))
        }
        self.init(composition, checkDeadlock: checkDeadlock, initial: initial)
    }

    init(_ composition: LinkedComposition, checkDeadlock: Bool, initial: [LinkedState]? = nil) {
        self.composition = composition
        self.checkDeadlock = checkDeadlock
        claims = composition.claims
        let assumptions = claims.filter { $0.kind == .assumption }
        starts = (initial ?? [composition.initial]).filter { start in
            assumptions.allSatisfy { composition.holds($0, in: start) }
        }
        let hasQueues = composition.members.count > 1 || !composition.families.isEmpty
        let mailboxClaims = hasQueues ? [SystemFormalNames.overfillCheckName, SystemFormalNames.unacceptedCheckName] : []
        invariants = claims.filter { $0.kind == .invariant }.map(\.name) + mailboxClaims
        goals = claims.filter { $0.kind == .reachable }.map(\.name)
        temporalClaims = claims.filter { Self.temporalKinds.contains($0.kind) }.map(\.name)
    }

    /// The report names a claim by the roles down to its member, omitting the top model's type.
    /// Keep assumptions and constraints even when the check selects no claims.
    package func checking(_ names: Set<String>) throws -> Self {
        let prefix = composition.members[0].typeName + "."
        let selected = Set(names.map { invariants.contains($0) ? $0 : prefix + $0 })
        let known = Set(invariants + goals + temporalClaims)
        guard selected.isSubset(of: known) else {
            throw ComposedRefusal(action: "claims " + selected.subtracting(known).sorted().joined(separator: ", "))
        }
        var side = self
        side.claims.removeAll { known.contains($0.name) && !selected.contains($0.name) }
        side.invariants.removeAll { !selected.contains($0) }
        side.goals.removeAll { !selected.contains($0) }
        side.temporalClaims.removeAll { !selected.contains($0) }
        return side
    }

    /// One search the compiler's facts permit. Its caller discards the run when a choice was ambiguous.
    package func swapping<Property>(_ search: ValueSymmetryPlan<Property>.Search,
                                    naming name: (Property) -> String) throws -> Self {
        var side = try checking(Set(search.claims.map(name)))
        guard side.temporalClaims.isEmpty else { throw ComposedRefusal(action: "swaps for temporal claims") }
        side.swaps = search.group
        return side
    }

    package enum Key: Hashable {
        case concrete(LinkedState)
        case swapped([TLAValue])
    }

    package var usesView: Bool { swaps != nil }

    package func key(of state: LinkedState, atLevel level: Int) throws -> Key {
        guard let swaps else { return .concrete(state) }
        guard ChoiceAmbiguity.isWatching else { throw ComposedRefusal(action: "swaps without watching #choose") }
        return .swapped(swaps.canonical([.record(composition.formal(state))]))
    }

    package func same(_ one: LinkedState, _ other: LinkedState) -> Bool { one == other }

    /// Every step the composer finds from the state, in its order: turns, inputs from outside, deliveries.
    package func moves(from state: LinkedState) throws -> [(move: LinkedMove, to: LinkedState)] {
        try evaluation(of: state).checked()
    }

    package mutating func expand(from state: LinkedState) throws -> [(move: LinkedMove, to: LinkedState)] {
        let row = waiting.removeValue(forKey: state) ?? evaluation(of: state)
        if !temporalClaims.isEmpty {
            var enabled = Set<LinkedFairnessCondition>()
            for move in row.moves {
                observed.formUnion(move.fairness)
                if move.to != state { enabled.formUnion(move.fairness) }
            }
            enabledRows.append(enabled)
        }
        return try row.checked()
    }

    /// The mailbox check needs the same delivery attempts as expansion: a busy receiver, a retired answer, and a
    /// delivery waiting for room are all distinct from a receiver refusing the front message.
    private struct Expansion {
        let moves: [LinkedMove]
        let refused: Bool
        let failure: NativeMachineEvaluationError?
        let uncountable: String?

        func checked() throws -> [(move: LinkedMove, to: LinkedState)] {
            if let failure { throw failure }
            if let step = uncountable {
                throw ComposedRefusal(action: "step \(step) because its message count is unbounded")
            }
            return moves.map { ($0, $0.to) }
        }
    }

    private func evaluation(of state: LinkedState) -> Expansion {
        var refused: [Int] = []
        var uncountable: [String] = []
        var failed: [(step: String, reason: NativeMachineEvaluationError)] = []
        let moves = composition.moves(of: state, refused: &refused, uncountable: &uncountable, failed: &failed)
        return Expansion(moves: moves, refused: !refused.isEmpty, failure: failed.first?.reason, uncountable: uncountable.first)
    }

    package func constraintHolds(at state: LinkedState) -> Bool {
        claims.filter { $0.kind == .constraint }.allSatisfy { composition.holds($0, in: state) }
    }

    package func permitted(from source: LinkedState, to target: LinkedState) -> Bool {
        composition.allows(from: source, to: target)
    }

    /// A system with mail waiting still has work even when its last process finished.
    package func stopped(_ state: LinkedState, hasMove: Bool) -> Bool {
        checkDeadlock && !hasMove && (state.queues.contains { !$0.isEmpty } || !composition.finished(state))
    }

    package mutating func broken(at state: LinkedState, atLevel level: Int) throws -> [String] {
        var violations = claims.filter { $0.kind == .invariant && !composition.holds($0, in: state) }.map(\.name)
        guard state.queues.contains(where: { !$0.isEmpty }) else { return violations }
        if invariants.contains(SystemFormalNames.overfillCheckName), composition.overfilled(state) {
            violations.append(SystemFormalNames.overfillCheckName)
        }
        guard invariants.contains(SystemFormalNames.unacceptedCheckName) else { return violations }
        let expansion = waiting[state] ?? evaluation(of: state)
        waiting[state] = expansion
        if expansion.refused { violations.append(SystemFormalNames.unacceptedCheckName) }
        return violations
    }

    package func met(at state: LinkedState) -> Set<String> {
        Set(claims.filter { $0.kind == .reachable && composition.holds($0, in: state) }.map(\.name))
    }

    private static let temporalKinds: [_LinkedClaimKind] = [.eventually, .alwaysEventually, .eventuallyAlways, .leadsTo]

    /// Label each move by its position in the retained row table. Rank it by the authored step name,
    /// just as a checked machine ranks actions, but keep the original position for fairness and replay.
    package mutating func judgment(over graph: StateGraph, states: [LinkedState], moves: [LinkedMove]) throws
        -> ComposedJudgment<String> {
        guard graph.count > 0, enabledRows.count == graph.count, states.count == graph.count, moves.count == graph.targets.count else {
            throw ComposedRefusal(action: "fairness on an incomplete graph")
        }
        conditions = observed.sorted {
            $0.name != $1.name ? $0.name < $1.name : $0.rank.lexicographicallyPrecedes($1.rank)
        }
        guard composition.fairnessReadable else {
            return { _ in .init(status: .unavailable, reason: .fairnessUnavailable) }
        }
        let scopes = conditions
        let positions = Dictionary(uniqueKeysWithValues: scopes.enumerated().map { ($0.element, $0.offset) })
        let takes = moves.map { move in move.fairness.map { positions[$0]! } }
        let labels = moves.map(\.step)
        var transitions: [Int: [GraphEdge<Int, Int>]] = [:]
        for source in 1...graph.count {
            transitions[source] = (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                GraphEdge(source: source, action: edge + 1, target: graph.targets[edge])
            }
        }
        // Enabledness includes raw moves discarded by constraints. Expansion already observed every row.
        let enabled = Dictionary(uniqueKeysWithValues: scopes.indices.map { index in
            (index, Dictionary(uniqueKeysWithValues: enabledRows.enumerated().map { source, row in
                (source + 1, row.contains(scopes[index]))
            }))
        })
        let checker = TemporalGraphAdapter<Int, Int, Int>(
            states: Set(1...graph.count), transitions: transitions,
            fairness: scopes.indices.map { (scope: $0, isStrong: scopes[$0].strong) },
            matches: { edge, scope in takes[edge - 1].contains(scope) },
            actionOrder: { labels[$0 - 1] < labels[$1 - 1] }, stateOrder: { $0 < $1 }, enabledness: enabled)
        let composition = self.composition
        let claims = self.claims
        return { name in
            guard let claim = claims.first(where: { $0.name == name }) else { throw ComposedRefusal(action: name) }
            let values = states.map { composition.holds(claim, in: $0) }
            let holds: @Sendable (Int, Int) throws -> Bool = { state, _ in values[state - 1] }
            let property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>
            switch claim.kind {
            case .eventually: property = .eventually(holds)
            case .alwaysEventually: property = .alwaysEventually(holds)
            case .eventuallyAlways: property = .eventuallyAlways(holds)
            case .leadsTo:
                let triggers = states.map { composition.from(claim, in: $0) ?? false }
                property = .leadsTo({ state, _ in triggers[state - 1] }, holds)
            default: throw ComposedRefusal(action: name)
            }
            return try checker.analyze(property, initialStates: graph.initial, renderScope: { scopes[$0].name })
        }
    }

    /// The state's fields, as the export writes them.
    package func fields(of state: LinkedState) -> [(name: String, value: String)] {
        composition.formal(state).fields.map { ($0.name, "\($0.value)") }
    }
}

extension LinkedComposition {
    /// The macro fixes the routes by declaration. Verify their numbering and the types behind the erased values
    /// before the first start's closures read another start.
    fileprivate func sharesWiring(with other: Self) -> Bool {
        guard inputs == other.inputs, callers == other.callers, members.count == other.members.count,
              families.count == other.families.count else { return false }
        for (one, two) in zip(members, other.members) {
            guard type(of: one.initial.base) == type(of: two.initial.base), one.role == two.role, one.holder == two.holder,
                  one.within == two.within, one.ports == two.ports, one.capacity == two.capacity,
                  one.outputsHandler == two.outputsHandler else { return false }
        }
        return zip(families, other.families).allSatisfy { one, two in
            one.role == two.role && one.holder == two.holder && one.within == two.within
                && one.capacity == two.capacity && one.outputsHandler == two.outputsHandler
        }
    }
}

/// A machine whose author's struct the composed Checker can read through `CompositionSide`.
package protocol _CompositionChecked {
    /// The side of the model from its starts, or nil when the composer can't take it.
    static func _compositionSide(_ initial: [Self], checkDeadlock: Bool) throws -> CompositionSide?
}

extension CompositionSide {
    /// A model without members, from each of its initial values.
    package static func single<Machine: StateMachine>(_ machines: [Machine], checkDeadlock: Bool) throws -> Self? {
        guard let start = machines.first as? any _HeldMachine & SystemMemberMachine else {
            return nil
        }
        guard let top = try start._systemModel() as? any _LinkedComposable else { return nil }
        return try Self(checking: top, from: machines, checkDeadlock: checkDeadlock)
    }
}

extension SystemMachine: _CompositionChecked where Spec.Model: _LinkedComposable, Spec.Model._Action == Spec.Action {
    package static func _compositionSide(_ initial: [Self], checkDeadlock: Bool) throws -> CompositionSide? {
        guard let start = initial.first else { return nil }
        for machine in initial {
            guard machine.copyBounds == start.copyBounds else { throw ExplorationError.configurationMismatch }
            guard machine.snapshot.queues.allSatisfy(\.isEmpty) else {
                throw ComposedRefusal(action: "an initial state with pending messages")
            }
        }
        return try start.withIDPools {
            try CompositionSide(checking: start._systemModel(), from: initial, checkDeadlock: checkDeadlock)
        }
    }
}
