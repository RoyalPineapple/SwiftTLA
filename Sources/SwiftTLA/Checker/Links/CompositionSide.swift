/// A model as the composed Checker's outer edge reads it from the author's structs alone: the composer
/// (`LinkedComposition`) runs each step in place on the author's own value (`_take`, `_apply`). No second state type
/// and no system machine. Claims are named by where their model sits: `Holder.lamp.neverLit`.
///
/// [dent] Temporal claims, views, freezes and fairness are not read yet: a temporal claim stays undecided
/// (`temporalNotJudged`).
package struct CompositionSide: ComposedSide {
    let composition: LinkedComposition
    let checkDeadlock: Bool
    let claims: [LinkedSystemClaim]
    /// The start, or none when an `@Assumption` fails of it.
    package let starts: [LinkedState]
    package let invariants: [String]
    package let goals: [String]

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
    }

    package func key(of state: LinkedState, atLevel level: Int) -> LinkedState { state }
    package func same(_ one: LinkedState, _ other: LinkedState) -> Bool { one == other }

    /// Every step the composer finds from the state, in its order: turns, inputs from outside, deliveries.
    package func moves(from state: LinkedState) -> [(move: String, to: LinkedState)] {
        var refused: [Int] = []
        return composition.successors(of: state, refused: &refused).map { ($0.step, $0.to) }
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

    /// The temporal claims, which this side does not judge yet.
    package var temporalNotJudged: [String] {
        claims.filter { [.eventually, .alwaysEventually, .eventuallyAlways, .leadsTo].contains($0.kind) }.map(\.name)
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

extension SystemMachine: _CompositionChecked where Spec.Model: _LinkedComposable, Spec.Model._Input == Spec.Action {
    package static func _compositionSide(_ initial: [Self], checkDeadlock: Bool) throws -> CompositionSide? {
        guard initial.count == 1, let start = initial.first else { return nil }
        // [dent] The inputs are the start's candidates, listed through the system machine's own part. A static list of
        // the model's inputs, written by the macro, replaces this, and the start is then the author's value as built.
        return CompositionSide(try start._systemModel(), inputs: try start.inputCandidates(), checkDeadlock: checkDeadlock)
    }
}
