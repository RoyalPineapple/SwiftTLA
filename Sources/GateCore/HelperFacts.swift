import SwiftTLACheckedModel

extension Expr {
    /// Both local actions and carried member offers read the source of the step.
    var asksEnabledness: Bool {
        switch kind {
        case .enabled, .memberEnabled: true
        default: children.contains { $0.asksEnabledness }
        }
    }
}

/// What a helper does that matters when calls move: the fields it reads and whether it can stop
/// the program, through the helpers it calls too.
struct HelperFacts {
    let reads: Set<Int>
    let canTrap: Bool
    let asksEnabledness: Bool
    // An unresolved call needs the full state, but cannot prove a late query.
    let unresolved: Bool
    var mayAskEnabledness: Bool { asksEnabledness || unresolved }

    /// The facts of every helper of a model, each closed over the helpers it calls.
    /// A helper the gate refused (`nil`) reads nothing and is taken to trap.
    static func of(_ helpers: [Model.Helper?]) -> [HelperFacts] {
        helpers.indices.map { start in
            var reads: Set<Int> = [], canTrap = false, asksEnabledness = false, unresolved = false
            var seen: Set<Int> = [], pending = [start]
            while let next = pending.popLast() {
                guard seen.insert(next).inserted, helpers.indices.contains(next) else { continue }
                guard let value = helpers[next]?.value else {
                    canTrap = true
                    unresolved = true
                    continue
                }
                reads.formUnion(value.readFields)
                asksEnabledness = asksEnabledness || value.asksEnabledness
                canTrap = canTrap || value.canTrapItself || value.calledHelpers.contains(next)
                pending += value.calledHelpers
            }
            return HelperFacts(reads: reads, canTrap: canTrap, asksEnabledness: asksEnabledness, unresolved: unresolved)
        }
    }
}
