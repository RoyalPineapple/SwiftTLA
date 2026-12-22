import SwiftTLA
import SwiftTLAMacros

/// Counts to three under a fair step and stays there. Every fair run reaches three, stays there, and never comes back
/// to zero or reaches four.
@TLAModel
struct FinishingCounter {
    private(set) var count = 0

    var isLow: Bool { count < 3 }

    @Fair @Action mutating func advance() throws {
        try #when(count < 3)
        count += 1
    }

    @Eventually var finishes: Bool { count == 3 }
    @Eventually var overshoots: Bool { count == 4 }
    @EventuallyAlways var settles: Bool { count == 3 }
    @AlwaysEventually var keepsRestarting: Bool { count == 0 }
    @LeadsTo(from: \Self.isLow) var climbs: Bool { count == 3 }
}

/// The same counter with no fairness: a run may stop before any step, so it need not reach three, although three is
/// reachable. A temporal mark is a claim about every run, not about one state.
@TLAModel
struct IdleCounter {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try #when(count < 3)
        count += 1
    }

    @Eventually var finishes: Bool { count == 3 }
    @Reachable var canFinish: Bool { count == 3 }
}

/// Counts up to two and then back to zero, forever, under a fair step.
@TLAModel
struct SwingingCounter {
    private(set) var count = 0
    private(set) var rising = true

    var isTop: Bool { count == 2 }

    @Fair @Action mutating func swing() {
        if rising { count += 1 } else { count -= 1 }
        if count == 2 { rising = false }
        if count == 0 { rising = true }
    }

    @AlwaysEventually var returnsToZero: Bool { count == 0 }
    @EventuallyAlways var staysLow: Bool { count < 2 }
    @LeadsTo(from: \Self.isTop) var comesDown: Bool { count == 0 }
}

/// A model with an owned member: the claims read the member's state, and the outer model's fair input drives it.
@TLAModel
struct MarkedTally {
    private(set) var count = 0

    @Action mutating func bump() throws {
        try #when(count < 2)
        count += 1
    }
}

@TLAModel
struct MarkedTallyHolder {
    @Owned private(set) var tally = MarkedTally()
    /// The holder's own record of its input. Fairness of the holder's action counts a step as progress only when the
    /// holder's own state changes, so without this field a fair run could stop before the first bump.
    private(set) var bumps = 0

    var isEmpty: Bool { tally.count == 0 }

    @Fair @Action mutating func bump() throws {
        try tally.bump()
        bumps += 1
    }

    @Eventually var reachesTwo: Bool { tally.count == 2 }
    @LeadsTo(from: \Self.isEmpty) var fills: Bool { tally.count == 2 }
    @AlwaysEventually var keepsEmptying: Bool { tally.count == 0 }
}

/// Hands out numbers and skips 2. Every move keeps the numbers in order, so the check about moves holds, although a
/// number was skipped.
@TLAModel
struct SkippingCounter {
    private(set) var nowServing = 0

    @Fair @Action mutating func callNext() throws {
        try #when(nowServing < 4)
        if nowServing == 1 {
            nowServing = 3
        } else {
            nowServing += 1
        }
    }

    @Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }
}

/// Hands out numbers and starts again at zero: the move from 3 back to 0 breaks the order.
@TLAModel
struct RestartingCounter {
    private(set) var nowServing = 0

    @Fair @Action mutating func callNext() {
        if nowServing == 3 {
            nowServing = 0
        } else {
            nowServing += 1
        }
    }

    @Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }
}

/// Three regulars who get hungry again after each meal. The counter serves someone who is hungry, with no promise about
/// whom, so it can keep feeding two of them while the third waits forever.
@TLAModel
struct ShoutingDeli {
    enum Regular: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) var hungry: Set<Regular> = [.ann, .bo, .cy]

    @Fair @Action mutating func serve(_ customer: Regular) throws {
        try #when(hungry.contains(customer))
        hungry.remove(customer)
    }

    @Fair(.each) @Action mutating func getHungry(_ customer: Regular) throws {
        try #when(!hungry.contains(customer))
        hungry.insert(customer)
    }

    @AlwaysEventually var everyoneEats: [Regular: Bool] {
        Dictionary(uniqueKeysWithValues: Regular.allCases.map { customer in (customer, !hungry.contains(customer)) })
    }
}

/// The same deli with a promise to each customer: whoever stays hungry is served in the end.
@TLAModel
struct FairDeli {
    enum Regular: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) var hungry: Set<Regular> = [.ann, .bo, .cy]

    @Fair(.each) @Action mutating func serve(_ customer: Regular) throws {
        try #when(hungry.contains(customer))
        hungry.remove(customer)
    }

    @Fair(.each) @Action mutating func getHungry(_ customer: Regular) throws {
        try #when(!hungry.contains(customer))
        hungry.insert(customer)
    }

    @AlwaysEventually var everyoneEats: [Regular: Bool] {
        Dictionary(uniqueKeysWithValues: Regular.allCases.map { customer in (customer, !hungry.contains(customer)) })
    }
}

/// Adds one at a time up to two; `look` changes nothing. Every move that changes the count adds exactly one.
@TLAModel
struct AddingTally {
    private(set) var count = 0

    @Action mutating func add() throws {
        try #when(count < 2)
        count += 1
    }

    @Action mutating func look() {}

    @Invariant var addsOne: Bool { count == previous.count + 1 }
}
