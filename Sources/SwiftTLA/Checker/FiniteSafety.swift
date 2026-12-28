/// Exactly the leaves with finite-prefix authority, in the order the author wrote them.
/// An implication or a conditional must wait for the temporal judge to select its scope.
package struct FiniteSafety<Snapshot: Hashable & Sendable>: Sendable {
    package typealias Predicate = @Sendable (Snapshot, Snapshot) throws -> Bool
    package let predicates: [_TemporalPredicate<Snapshot>]
    let entirelyFinite: Bool

    package init(_ condition: TemporalCondition<Predicate>) {
        self.init(bound: condition.bound())
    }

    package init(bound condition: TemporalCondition<_TemporalPredicate<Snapshot>>) {
        var leaves: [_TemporalPredicate<Snapshot>] = []
        var finite = true
        func collect(_ clause: TemporalCondition<_TemporalPredicate<Snapshot>>) {
            switch clause {
            case .always(let predicate): leaves.append(predicate)
            case .all(let children): children.forEach(collect)
            default: finite = false
            }
        }
        collect(condition)
        predicates = leaves
        entirelyFinite = finite
    }

    /// A root supplies one state observation per leaf. A move supplies the arriving state
    /// and then the explicit transition. Stop at the first false answer, as for a throwing leaf.
    func firstFailure(from predecessor: Snapshot?, to successor: Snapshot,
                      retaining remaining: (TemporalReadings) -> Void = { _ in }) throws -> (leaf: Int, move: Bool)? {
        var readings = TemporalReadings()
        defer { if !entirelyFinite && !readings.isEmpty { remaining(readings) } }
        for (leaf, predicate) in predicates.enumerated() {
            if predicate.scope != .move, try !readings.answer(predicate, at: 0, successor, successor) {
                return (leaf, false)
            }
            if predicate.scope != .state, let predecessor, try !readings.answer(predicate, at: 1, predecessor, successor) {
                return (leaf, true)
            }
        }
        return nil
    }
}

/// A concrete finite probe is discharged before any identity projection.
/// Store rejections, plus sibling columns a mixed declaration already produced.
/// The judge asks for one leaf at a time, in declaration order through conjunctions only.
package struct FiniteSafetyReceipt: Sendable {
    fileprivate struct Column: Sendable {
        var states: Set<Int> = []
        var moves: Set<Int> = []
    }
    var readings = TemporalReadings()
    fileprivate var columns: [Int: Column] = [:]
    package init() {}

    /// Both numbers come from Explore, starting at one. A move slot is absent for a state failure.
    mutating func record(leaf: Int, state: Int, move: Int?) {
        if let move {
            columns[leaf, default: .init()].moves.insert(move)
        } else {
            columns[leaf, default: .init()].states.insert(state)
        }
    }

    func values(for leaf: Int) -> (states: Set<Int>, moves: Set<Int>) {
        guard let column = columns[leaf] else { return ([], []) }
        return (column.states, column.moves)
    }
}
