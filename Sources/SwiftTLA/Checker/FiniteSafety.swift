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
    package func observe(from predecessor: Snapshot?, to successor: Snapshot) throws -> [Bool] {
        try observe(from: predecessor, to: successor, in: .init())
    }

    package func observe(from predecessor: Snapshot?, to successor: Snapshot, in occurrence: FiniteOccurrence) throws -> [Bool] {
        var answers: [Bool] = []
        answers.reserveCapacity(predicates.count * (predecessor == nil ? 1 : 2))
        for predicate in predicates {
            let state = try FiniteOccurrence.$current.withValue((occurrence, predecessor == nil ? .root : .arrival)) {
                try predicate(successor, successor)
            }
            answers.append(state)
            guard state else { break }
            if let predecessor {
                let edge = try FiniteOccurrence.$current.withValue((occurrence, .move)) {
                    try predicate(predecessor, successor)
                }
                answers.append(edge)
                guard edge else { break }
            }
        }
        return answers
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
