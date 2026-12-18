/// Chooses which process member the runtime runs next, so that the runtime keeps the fairness the model declares.
///
/// Process steps are private: only the runtime takes them. When a process is fair, the runtime must not
/// starve a member, and a run must be replayable. This value holds the one piece of state the decision
/// needs, the order in which the members last ran, and makes the decision with the engine model's own
/// function, `FairScheduling.nextToRun(order:enabled:oldestFirst:)` (Sources/SwiftTLAEngineModels/FairScheduling.swift).
/// The model's `pick` step calls that function, so the choice made here is the choice the checker and TLC
/// checked. The function in this module is the generated copy of the model (Sources/SwiftTLA/Engine).
///
/// Members are numbered `1...count`. The caller owns the numbering, which must not change while the
/// scheduler lives (the generated machine's fairness conditions, in their sorted order, give one).
///
/// - `.roundRobin` gives weak fairness: a member whose step stays enabled runs within `count` picks.
/// - `.oldestFirst` gives strong fairness: a member that is enabled at a pick and passed over is passed over at
///   most `count - 1` times before it runs. This is TLA+ strong fairness only when every state in which a
///   member is enabled is followed by a pick, which holds when the runtime runs process steps until none is
///   enabled before it takes the next action from outside. See the model for the argument.
///
/// The choice depends only on `order` and the enabled members, so a replay from the same order that sees the
/// same enabled members picks the same members. A runtime that saves a machine to resume it later saves
/// `order` with it.
package struct FairProcessScheduler: Hashable, Sendable {
    package enum Rule: Hashable, Sendable {
        /// The first enabled member after the one that ran last, in cyclic order of number. Weak fairness.
        case roundRobin
        /// The enabled member that ran longest ago. Strong fairness.
        case oldestFirst
    }

    package let rule: Rule
    /// Each member once: the one that ran longest ago first, the one that ran last at the end.
    package private(set) var order: [Int]

    /// A scheduler for `count` members that have not run, in order of number: round robin starts at member 1.
    package init(count: Int, rule: Rule) {
        precondition(count > 0, "A fair scheduler needs at least one process member.")
        self.rule = rule
        order = Array(1...count)
    }

    /// A scheduler that resumes from a saved `order`, which must hold `1...order.count` once each.
    package init(order: [Int], rule: Rule) {
        precondition(!order.isEmpty && order.sorted() == Array(1...order.count),
                     "The order must hold each member once.")
        self.rule = rule
        self.order = order
    }

    package var count: Int { order.count }

    /// Chooses the member to run among the `enabled` members and records that it runs, or returns nil when no member
    /// is enabled. Call it only when the runtime will take the chosen member's step: the pick and the record are one
    /// decision, as they are one step of the model.
    package mutating func pick(among enabled: Set<Int>) -> Int? {
        precondition(enabled.allSatisfy { (1...count).contains($0) }, "An enabled member is not a member.")
        guard !enabled.isEmpty else { return nil }
        let chosen = FairScheduling.nextToRun(order: order, enabled: enabled, oldestFirst: rule == .oldestFirst)
        order = FairScheduling.afterRunning(chosen, in: order)
        return chosen
    }
}
