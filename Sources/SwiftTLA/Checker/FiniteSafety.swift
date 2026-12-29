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

/// The winning retained prefix, if any, plus sibling observations already obtained
/// from the same Swift property. All physical slots are one-based in Explore's order.
package struct FiniteSafetyReceipt: Sendable {
    var readings = TemporalReadings()
    var failure: (leaf: Int, prefix: Trace)?
    package init() {}
}
