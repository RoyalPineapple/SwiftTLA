/// A model as the composed Checker's outer edge reads it from the author's structs alone: the composer
/// (`LinkedComposition`) runs each step in place on the author's own value (`_take`, `_apply`). No second state type
/// and no system machine. Claims are named by where their model sits: `Holder.lamp.neverLit`.
///
/// Temporal claims are judged under the fairness the author marks (`_LinkedComposable._linkedFairness`). A model
/// whose marks the macro can't write yet has its temporal claims left undecided, never judged without them.
///
/// [dent] Views and freezes are not read yet.
package struct CompositionSide: ComposedSide {
    let composition: LinkedComposition
    let checkDeadlock: Bool
    let claims: [LinkedSystemClaim]
    /// The start, or none when an `@Assumption` fails of it.
    package let starts: [LinkedState]
    package let invariants: [String]
    package let goals: [String]
    package let temporalClaims: [String]
    /// The fairness conditions the graph's moves fall under, sorted by name, once the graph is judged.
    package private(set) var conditions: [LinkedFairnessCondition] = []

    /// The composition of `top`, which takes `inputs` from outside. Nil while some member is one the composer cannot
    /// read yet.
    package init?<Top: _LinkedComposable>(_ top: Top, inputs: [Top._Input], checkDeadlock: Bool) {
        guard let composition = LinkedComposition(composing: top, inputs: inputs) else { return nil }
        self.init(composition, checkDeadlock: checkDeadlock)
    }

    init(_ composition: LinkedComposition, checkDeadlock: Bool) {
        self.composition = composition
        self.checkDeadlock = checkDeadlock
        claims = composition.claims
        let start = composition.initial
        let assumed = claims.filter { $0.kind == .assumption }.allSatisfy { composition.holds($0, in: start) }
        starts = assumed ? [start] : []
        invariants = claims.filter { $0.kind == .invariant }.map(\.name)
        goals = claims.filter { $0.kind == .reachable }.map(\.name)
        temporalClaims = claims.filter { Self.temporalKinds.contains($0.kind) }.map(\.name)
    }

    package func key(of state: LinkedState, atLevel level: Int) -> LinkedState { state }
    package func same(_ one: LinkedState, _ other: LinkedState) -> Bool { one == other }

    /// Every step the composer finds from the state, in its order: turns, inputs from outside, deliveries.
    package func moves(from state: LinkedState) -> [(move: LinkedMove, to: LinkedState)] {
        var refused: [Int] = []
        return composition.moves(of: state, refused: &refused).map { ($0, $0.to) }
    }

    package func constraintHolds(at state: LinkedState) -> Bool {
        claims.filter { $0.kind == .constraint }.allSatisfy { composition.holds($0, in: state) }
    }

    package func permitted(from source: LinkedState, to target: LinkedState) -> Bool {
        composition.allows(from: source, to: target)
    }

    /// No step, and some process has not finished (`_finished`).
    package func stopped(_ state: LinkedState, hasMove: Bool) -> Bool {
        checkDeadlock && !hasMove && !composition.finished(state)
    }

    package func broken(at state: LinkedState, atLevel level: Int) -> [String] {
        claims.filter { $0.kind == .invariant && !composition.holds($0, in: state) }.map(\.name)
    }

    package func met(at state: LinkedState) -> Set<String> {
        Set(claims.filter { $0.kind == .reachable && composition.holds($0, in: state) }.map(\.name))
    }

    private static let temporalKinds: [_LinkedClaimKind] = [.eventually, .alwaysEventually, .eventuallyAlways, .leadsTo]

    /// Each condition some move of the graph falls under: a move takes it when it changes the state, and a state
    /// enables it when such a move can run there.
    package mutating func promises(over graph: StateGraph, states: [LinkedState], moves: [LinkedMove]) -> Fairness {
        let available = states.map { self.moves(from: $0).map(\.move) }
        conditions = Set(available.joined().flatMap(\.fairness)).sorted {
            $0.name != $1.name ? $0.name < $1.name : $0.rank.lexicographicallyPrecedes($1.rank)
        }
        let position = Dictionary(uniqueKeysWithValues: conditions.enumerated().map { ($0.element, $0.offset) })
        let count = conditions.count
        var takes = Array(repeating: false, count: graph.targets.count * count)
        var enabled = Array(repeating: false, count: graph.count * count)
        for source in 1..<graph.count + 1 {
            for edge in graph.offsets[source - 1]..<graph.offsets[source]
            where states[source - 1] != states[graph.targets[edge] - 1] {
                for condition in moves[edge].fairness { takes[edge * count + position[condition]!] = true }
            }
            for move in available[source - 1] where move.to != states[source - 1] {
                for condition in move.fairness { enabled[(source - 1) * count + position[condition]!] = true }
            }
        }
        return Fairness(strong: conditions.map(\.strong), takes: takes, enabled: enabled)
    }

    /// A temporal claim over the graph: one part of its kind, from the states where its `Bool` holds and, for
    /// `@LeadsTo`, where it starts from. Undecided when some member's fairness can't be read.
    package func claim(_ name: String, over graph: StateGraph, states: [LinkedState]) -> TemporalClaim {
        let none = StateSet(members: states.map { _ in false })
        guard composition.fairnessReadable, let claim = claims.first(where: { $0.name == name }) else {
            let all = StateSet(members: states.map { _ in true })
            return TemporalClaim(parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: [])],
                                 settled: .unavailable)
        }
        let holds = StateSet(members: states.map { composition.holds(claim, in: $0) })
        let kind: TemporalKind = switch claim.kind {
        case .eventually: .eventually
        case .alwaysEventually: .alwaysEventually
        case .eventuallyAlways: .eventuallyAlways
        default: .leadsTo
        }
        let trigger = claim.kind == .leadsTo
            ? StateSet(members: states.map { composition.from(claim, in: $0) ?? false }) : none
        return TemporalClaim(parts: [TemporalPart(kind: kind, holds: holds, trigger: trigger, steps: [], parts: [])],
                             settled: .none)
    }

    /// The state's fields, as the export writes them.
    package func fields(of state: LinkedState) -> [(name: String, value: String)] {
        composition.formal(state).fields.map { ($0.name, "\($0.value)") }
    }
}

/// A machine whose author's struct the composed Checker can read through `CompositionSide`.
package protocol _CompositionChecked {
    /// The side of the model from its one start, or nil when the composer can't take it.
    static func _compositionSide(_ initial: [Self], checkDeadlock: Bool) throws -> CompositionSide?
}

extension CompositionSide {
    /// The side of a single model, the machine `machines` hold at its one start: its inputs are the machine's input
    /// candidates (`LiveMachine._isInput`), taken as the author's `_Input`s. Nil when the machine does not run on the
    /// author's struct, the struct is not one the composer reads, or the model has several starts.
    package static func single<Machine: StateMachine>(_ machines: [Machine], checkDeadlock: Bool) throws -> Self? {
        guard machines.count == 1, let start = machines.first as? any _HeldRunning else { return nil }
        return try opened(start, checkDeadlock: checkDeadlock)
    }

    private static func opened<Held: _HeldRunning>(_ start: Held, checkDeadlock: Bool) throws -> Self? {
        let inputs = try start.actionCandidates().filter(Held._isInput)
        guard let model = try start._heldLoaded() as? any _LinkedComposable else { return nil }
        return side(model, inputs, checkDeadlock: checkDeadlock)
    }

    private static func side<Top: _LinkedComposable, Action>(_ top: Top, _ inputs: [Action], checkDeadlock: Bool) -> Self? {
        guard let typed = inputs as? [Top._Input] else { return nil }
        return Self(top, inputs: typed, checkDeadlock: checkDeadlock)
    }
}

extension SystemMachine: _CompositionChecked where Spec.Model: _LinkedComposable, Spec.Model._Input == Spec.Action {
    package static func _compositionSide(_ initial: [Self], checkDeadlock: Bool) throws -> CompositionSide? {
        guard initial.count == 1, let start = initial.first else { return nil }
        // [dent] The inputs are the start's candidates, listed through the system machine's own part. A static list of
        // the model's inputs, written by the macro, replaces this, and the start is then the author's value as built.
        return CompositionSide(try start._systemModel(), inputs: try start.inputCandidates(), checkDeadlock: checkDeadlock)
    }
}
