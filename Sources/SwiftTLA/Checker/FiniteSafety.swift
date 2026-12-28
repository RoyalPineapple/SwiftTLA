/// Exactly the leaves with finite-prefix authority, in the order the author wrote them.
/// An implication or a conditional must wait for the temporal judge to select its scope.
package struct FiniteSafety<Snapshot: Hashable & Sendable>: Sendable {
    package typealias Predicate = @Sendable (Snapshot, Snapshot) throws -> Bool
    package let predicates: [Predicate]
    let entirelyFinite: Bool

    package init(_ condition: TemporalCondition<Predicate>) {
        var leaves: [Predicate] = []
        var finite = true
        func collect(_ clause: TemporalCondition<Predicate>) {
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
    func firstFailure(from predecessor: Snapshot?, to successor: Snapshot) throws -> (leaf: Int, move: Bool)? {
        for (leaf, predicate) in predicates.enumerated() {
            guard try predicate(successor, successor) else { return (leaf, false) }
            if let predecessor, try !predicate(predecessor, successor) { return (leaf, true) }
        }
        return nil
    }
}

/// A concrete finite probe is discharged before any identity projection. Only negative
/// observations need payloads. Reachable accepted states and slots are otherwise positive.
/// The judge asks for one leaf at a time, in declaration order through conjunctions only.
package struct FiniteSafetyReceipt: Sendable {
    fileprivate struct Column: Sendable {
        var states: Set<Int> = []
        var moves: Set<Int> = []
    }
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
