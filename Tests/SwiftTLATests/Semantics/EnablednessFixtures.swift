import SwiftTLA
import SwiftTLAMacros

// Formal-boundary fixture: an invalid action exposes premature enabledness evaluation. `divide` divides by zero from the
// first state, which traps in the authored method, so the tests read only the guards that never ask about it there.
@TLAModel
struct GuardedEnabledness {
    private(set) var count: Int = 0

    @Action mutating func divide() { count = 1 / count }
    @Action mutating func stay() throws { try #when(true) }
    @Action mutating func guardedStay() throws { try #when(count == 0 || isEnabled(.action(.divide))) }
    @Action mutating func blocked() throws { try #when(count > 0 && isEnabled(.action(.divide))) }

    @Constraint var admissibleCount: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Invariant var guardedInvariant: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Invariant var demandedInvariant: Bool { isEnabled(.action(.divide)) }
    @Reachable var guardedReachable: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Reachable var demandedReachable: Bool { isEnabled(.action(.divide)) }

    @Temporal var stutter: TemporalProperty { .alwaysStep(on: count) { before, after in isEnabled(.action(.divide)) } }
    @Temporal var guarded: TemporalProperty { .always(count == 0 || isEnabled(.action(.divide))) }
    @Temporal var alternative: TemporalProperty { .always(isEnabled(.action(.stay)) || isEnabled(.action(.divide))) }
    @Temporal var demanded: TemporalProperty { .always(isEnabled(.action(.divide))) }
    @Temporal var transitive: TemporalProperty { .always(isEnabled(.action(.guardedStay))) }
}

/// `advance` adds a configured amount while the count is below 2, with weak fairness over all its amounts; `finish`
/// is enabled from 2 on, with strong fairness. The invariant states when each is enabled.
@TLAModel
struct BoundStepEnabledness {
    package let choices: Set<Int>

    private(set) var count: Int = 0

    @Fair @Action mutating func advance(@In(\Self.choices) amount: Int) throws {
        try #when(count < 2)
        count += amount
    }

    @Fair(.strong) @Action mutating func finish() throws {
        try #when(count >= 2)
    }

    @TLAName("Enabled") @Invariant var enabledMatchesGuards: Bool {
        choices.contains { amount in isEnabled(.action(.advance(amount: amount))) } == (!choices.isEmpty && count < 2)
            && isEnabled(.action(.finish)) == (count >= 2)
    }

    @TLAName("Finished") @Temporal var finished: TemporalProperty { .eventually(isEnabled(.action(.finish))) }
}

/// Only the state constraint queries enabledness. The input stays enabled for
/// another payload after switching tickets, but the selected ticket no longer is.
@TLAModel
struct ConstraintOnlyEnabledness {
    private(set) var ticket = 2

    @TLAName("InspectTicket") @Action mutating func inspect(@In(1...2) requested: Int) throws {
        try #when(requested == ticket)
    }

    @Action mutating func switchTicket() { ticket = 1 }

    @TLAName("SelectedTicketEnabled") @StateView var canInspect: Bool {
        isEnabled(.action(.inspect(requested: 2)))
    }

    var mayProceed: Bool { canInspect }

    @TLAName("Admitted") @Constraint var admitted: Bool { mayProceed }
}

/// Only the transition constraint queries the selected input's current enabledness.
@TLAModel
struct TransitionOnlyEnabledness {
    private(set) var ticket = 2

    @TLAName("InspectTicket") @Action mutating func inspect(@In(1...2) requested: Int) throws {
        try #when(requested == ticket)
    }

    @Action mutating func switchTicket() { ticket = 1 }

    @TLAName("SelectedTicketEnabled") @StateView var canInspect: Bool {
        isEnabled(.action(.inspect(requested: 2)))
    }

    var mayProceed: Bool { canInspect }

    @TLAName("Admitted") @ActionConstraint func admitted(next: Self) -> Bool { mayProceed && next.ticket == 1 }
}

/// The first arm refuses. The next two share an endpoint, but each has its own receipt.
@TLAModel
struct EnabledChoiceLeaf {
    private(set) var value = 0

    @Action mutating func choose() throws {
        let arm = try #oneOf(0...3)
        try #when(arm > 0)
        value = arm == 3 ? 2 : 1
    }

    @Invariant var ready: Bool { isEnabled(.action(.choose)) }
    @Constraint var stayAtRoot: Bool { value == 0 }
    @Temporal var fairFirst: TemporalProperty {
        .all([.eventually(value == 1), .always(value == 0)])
    }
    @Temporal var finiteFirst: TemporalProperty {
        .all([.always(value == 0), .eventually(value == 1)])
    }
    @Temporal var available: TemporalProperty { .eventually(isEnabled(.action(.choose))) }
}
