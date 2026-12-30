/// Exactly the leaves with finite-prefix authority, in the order the author wrote them.
/// An implication or a conditional must wait for the temporal judge to select its scope.
struct FiniteSafety<Snapshot: Hashable & Sendable>: Sendable {
    let predicates: [(predicate: _TemporalPredicate<Snapshot>, conjunct: Int?)]
    let remaining: TemporalCondition<_TemporalPredicate<Snapshot>>?
    /// A later fair conjunct cannot outrank a failure in this leading finite portion.
    let leadingCount: Int
    var entirelyFinite: Bool { remaining == nil }

    init(bound condition: TemporalCondition<_TemporalPredicate<Snapshot>>) {
        var leaves: [(_TemporalPredicate<Snapshot>, Int?)] = []
        var finite = true
        var leading = 0
        func collect(_ clause: TemporalCondition<_TemporalPredicate<Snapshot>>, conjunct: Int? = nil) {
            switch clause {
            case .always(let predicate):
                if finite { leading += 1 }
                leaves.append((predicate, conjunct))
            case .all(let children):
                for (index, child) in children.enumerated() { collect(child, conjunct: conjunct ?? index) }
            default: finite = false
            }
        }
        collect(condition)
        leadingCount = leading
        predicates = leaves
        remaining = finite ? nil : condition
    }

    /// A root supplies one state observation per leaf. A move supplies the arriving state
    /// and then the explicit transition. Stop at the first false answer, as for a throwing leaf.
    func firstFailure(from predecessor: Snapshot?, to successor: Snapshot, reading query: _AuthoredCursor.Query,
                      retaining retain: (TemporalReadings) -> Void = { _ in }) throws -> (leaf: Int, move: Bool)? {
        var readings = TemporalReadings()
        defer { if !entirelyFinite && !readings.isEmpty { retain(readings) } }
        for (leaf, (predicate, _)) in predicates.enumerated() {
            if predicate.scope != .move, try !readings.answer(predicate, at: 0, successor, successor, reading: query) {
                return (leaf, false)
            }
            if predicate.scope != .state, let predecessor, try !readings.answer(predicate, at: 1, predecessor, successor, reading: query) {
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
