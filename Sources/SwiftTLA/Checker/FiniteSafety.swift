/// Exactly the leaves with finite-prefix authority, in the order the author wrote them.
/// An implication or a conditional must wait for the temporal judge to select its scope.
struct FiniteSafety<Snapshot: Hashable & Sendable>: Sendable {
    private let ids: [String]?
    let predicates: [(predicate: _TemporalPredicate<Snapshot>, conjunct: Int?)]
    let remaining: TemporalCondition<_TemporalPredicate<Snapshot>>?
    /// A later fair conjunct cannot outrank a failure in this leading finite portion.
    let leadingCount: Int
    var entirelyFinite: Bool { remaining == nil }

    func id(for conjunct: Int?) -> String? {
        guard let conjunct, let ids, ids.indices.contains(conjunct) else { return nil }
        return ids[conjunct]
    }

    init(bound condition: TemporalCondition<_TemporalPredicate<Snapshot>>, ids: [String]? = nil) {
        self.ids = ids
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

    /// Cut only at a direct safety leaf. Conditional children stay together
    /// because their predicates have no authority over a raw arrival.
    func earlierSiblings(before leaf: Int) throws -> TemporalCondition<_TemporalPredicate<Snapshot>> {
        typealias Condition = TemporalCondition<_TemporalPredicate<Snapshot>>
        var seen = 0
        func preceding(_ condition: Condition) -> Condition? {
            switch condition {
            case .all(let children):
                var prefix: [Condition] = []
                for child in children {
                    if let clause = preceding(child) { prefix.append(clause) }
                    if seen > leaf { break }
                }
                return .all(prefix)
            case .always:
                seen += 1
                return seen > leaf ? nil : condition
            default: return condition
            }
        }
        guard let remaining, let prefix = preceding(remaining), seen == leaf + 1 else {
            throw ExplorationError.configurationMismatch
        }
        return prefix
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
