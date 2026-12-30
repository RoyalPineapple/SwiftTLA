import SwiftTLA
import SwiftTLAMacros

/// Counts to two and starts again: no deadlock, and the invariant holds in all three states.
@TLAModel
struct CyclingCounter {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @Action mutating func reset() throws {
        try #when(value == 2)
        value = 0
    }

    @Invariant var belowThree: Bool { value < 3 }
}

/// Counts one step too far: the invariant fails at three.
@TLAModel
struct OvershootingCounter {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try #when(value < 3)
        value += 1
    }

    @Action mutating func reset() throws {
        try #when(value == 3)
        value = 0
    }

    @Invariant var belowThree: Bool { value < 3 }
}

/// The first step adds past `Int.max`, which traps in the author's own `+=`.
@TLAModel
struct OverflowingCounter {
    private(set) var count: Int = Int.max

    @Action mutating func increment() throws {
        count += 1
    }
}

/// The action returns three times. Its fourth call traps in the same child.
@TLAModel
struct LateOverflow {
    private(set) var count = Int.max - 3

    @Action mutating func increment() throws {
        count += 1
    }
}

/// Both picks reach the row buffer. Only the second is admitted and becomes the next source.
@TLAModel
struct BufferedOverflow {
    private(set) var count = Int.max - 1

    @Action mutating func increment() throws {
        if try #oneOf([false, true]) {
            count += 1
        }
    }

    @ActionConstraint func changes(next: Self) -> Bool { next.count != count }
}

/// The second step divides by zero. The original source is exactly the configured stride.
@TLAModel
struct ConfiguredDivision {
    let stride: Int
    private(set) var count = 0

    @Action mutating func increment() throws {
        if count == 0 {
            count = stride
        } else {
            count = stride / (stride - count)
        }
    }
}

/// Arrivals at 0 and 1 satisfy the constraint. Testing 2 divides by zero.
@TLAModel
struct ArrivalConstraintTrap {
    private(set) var value = 0

    @Action mutating func increment() throws {
        value += 1
    }

    @Constraint var admitted: Bool { 2 / (2 - value) > 0 }
}

/// The holder's invariant traps on the second arrival. The trace must still end at its predecessor.
@TLAModel
struct ArrivalInvariantTrap {
    @Owned private(set) var counter = CyclingCounter()

    @Action mutating func advance() throws { try counter.advance() }

    @Invariant var positiveShare: Bool { 2 / (2 - counter.value) > 0 }
}

/// The first candidate refuses. The next domain traps before a concrete action exists.
@TLAModel
struct FailingInputDomain {
    let upper: Int
    private(set) var value = 0

    @Action mutating func previous() throws {
        try #when(value == 1)
        value = 0
    }

    var numbers: ClosedRange<Int> { 1...upper }

    @Action mutating func select(@In(\Self.numbers) number: Int) throws {
        value = number
    }
}

/// At value one, advance succeeds before the next domain traps. The source is still one.
@TLAModel
struct FailingOwnerInputDomain {
    @Owned private(set) var counter = CyclingCounter()

    @Action mutating func advance() throws { try counter.advance() }

    var numbers: ClosedRange<Int> { 1...(1 - counter.value) }

    @Action mutating func select(@In(\Self.numbers) number: Int) throws {
        // The body accepts 2. Only the external domain rules it out.
        try #when(number > 0)
        try counter.advance()
    }
}

/// Seat 3 is offered but has no entry, so `sold[3]!` traps.
@TLAModel
struct TicketOffice {
    private(set) var sold: [Int: Bool] = [1: false, 2: false]

    @Action mutating func sell(@In(1...3) seat: Int) throws {
        try #when(!sold[seat]!)
        sold[seat] = true
    }
}

/// `CyclingCounter` with a fair step, a state constraint and an action constraint. Neither constraint removes a state
/// of the cycle, so the check holds over the same three states.
@TLAModel
struct ConstrainedCyclingCounter {
    private(set) var value = 0

    @Fair @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @Action mutating func reset() throws {
        try #when(value == 2)
        value = 0
    }

    @Constraint var belowFive: Bool { value < 5 }

    @ActionConstraint func changes(next: Self) -> Bool { next.value != value }

    @Invariant var belowThree: Bool { value < 3 }
}

/// State and a claim, and no steps: its states are its two starts, and the claim is checked on each.
@TLAModel
struct StartingStatesOnly {
    private(set) var value: Int = #anyOf(Set([1, 2]))

    @Invariant var positive: Bool { value > 0 }
}

/// `CyclingCounter` with a second invariant that divides by zero in every state. A check that evaluates it crashes, so
/// a check that selects only `belowThree` passes only when the other claim is not evaluated at all.
@TLAModel
struct DividingCounter {
    private(set) var value = 0
    private(set) var divisor = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @Action mutating func reset() throws {
        try #when(value == 2)
        value = 0
    }

    @Invariant var belowThree: Bool { value < 3 }

    @Invariant var dividesEvenly: Bool { value / divisor == 0 }
}

/// Takes two steps and then has none. It has no process, so its last state is no stop.
@TLAModel
struct RunningOut {
    private(set) var left = 2

    @Action mutating func take() throws {
        try #when(left > 0)
        left -= 1
    }
}

/// Alternates between 0 and 1 forever under a fair step, so it never reaches 2: the temporal claim fails on a cycle.
@TLAModel
struct AlternatingCounter {
    private(set) var count = 0

    @Fair @Action mutating func advance() {
        count = 1 - count
    }

    @Temporal var reachesTwo: TemporalProperty { .eventually(count == 2) }

    @Reachable var reachesOne: Bool { count == 1 }
}

/// A bell pressed once; its ring lights the lamp.
@TLAModel
struct DoorbellButton {
    @Outputs enum Output: Hashable, Sendable { case ring }

    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < 1)
        presses += 1
        outputs.ring()
    }
}

@TLAModel
struct DoorbellLamp {
    fileprivate(set) var lit = false

    @Action mutating func light() throws {
        try #when(!lit)
        lit = true
    }
}

/// A model with members: the button's ring lights the lamp inside the press. After the press nothing is left to do.
/// No member has a process, so the last state is no stop.
@TLAModel
struct Doorbell {
    @Owned private(set) var button = DoorbellButton()
    @Owned private(set) var lamp = DoorbellLamp()

    @Action mutating func press() throws {
        try #when(!lamp.lit)
        try button.press()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: DoorbellButton.Output) throws {
        switch output {
        case .ring: try lamp.light()
        }
    }

    @Invariant var litOnlyAfterPress: Bool { !lamp.lit || button.presses == 1 }
}

/// A bell pressed up to its limit; each ring lights the lamp up to the same count.
@TLAModel
struct LimitedButton {
    @Outputs enum Output: Hashable, Sendable { case ring }

    let limit: Int
    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < limit)
        presses += 1
        outputs.ring()
    }
}

@TLAModel
struct CountingLamp {
    fileprivate(set) var lit = 0

    @Action mutating func light() throws {
        lit += 1
    }
}

/// A model with members and a configuration of its own: its init builds the button from it.
@TLAModel
struct LimitedDoorbell {
    let presses: Int
    @Owned private(set) var button: LimitedButton
    @Owned private(set) var lamp = CountingLamp()

    init(presses: Int) {
        self.presses = presses
        button = LimitedButton(limit: presses)
    }

    @Action mutating func press() throws {
        try button.press()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: LimitedButton.Output) throws {
        switch output {
        case .ring: try lamp.light()
        }
    }

    @Invariant var litNoMoreThanPressed: Bool { lamp.lit <= button.presses }
}

/// A process that arrives and departs, then ends. Its end is finished, not stopped.
@TLAModel
struct FinishingVisit {
    @Outputs enum Output: Hashable, Sendable { case arrived }

    private(set) var visits = 0

    @Process private static func run() async throws {
        try await arrive()
        try await depart()
    }

    @Step private mutating func arrive() {
        visits += 1
        outputs.arrived()
    }

    @Step private mutating func depart() { visits += 1 }
}

/// A process that arrives and then waits for a departure that never comes: it has not finished and no step can run, so
/// the state after the arrival is a stop.
@TLAModel
struct StuckVisit {
    @Outputs enum Output: Hashable, Sendable { case arrived }

    private(set) var visits = 0

    @Process private static func run() async throws {
        try await arrive()
        try await depart()
    }

    @Step private mutating func arrive() {
        visits += 1
        outputs.arrived()
    }

    @Step private mutating func depart() throws {
        try #when(visits > 1)
        visits += 1
    }
}

@TLAModel
struct FinishingVisitSystem {
    @Owned private(set) var visit = FinishingVisit()
    @Owned private(set) var doorbell = Doorbell()

    @Action mutating func press() throws {
        try doorbell.press()
    }

    @Outputs(of: \Self.visit)
    private mutating func visitSaid(_ output: FinishingVisit.Output) {
        switch output {
        case .arrived: break
        }
    }
}

@TLAModel
struct StuckVisitSystem {
    @Owned private(set) var visit = StuckVisit()
    @Owned private(set) var doorbell = Doorbell()

    @Action mutating func press() throws {
        try doorbell.press()
    }

    @Outputs(of: \Self.visit)
    private mutating func visitSaid(_ output: StuckVisit.Output) {
        switch output {
        case .arrived: break
        }
    }
}

@TLAModel
struct RenamedFairnessProfile {
    private(set) var entered = false

    @Process
    private static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await wait(member)
            try await enter(member)
        }
    }

    @Step private func wait(_ member: Int) {}

    @Step private mutating func enter(_ member: Int) { entered = member == 0 }

    @TLAName("NoProgressAssumption") @Fairness
    var noProgressAssumption: FairnessRule<Action> { .excluding([.wait, .enter]) }
}

/// Maps one through a configured length in its own init. Swift's `1...length` traps for a length of zero, so a check of
/// that configuration has no state to start from.
@TLAModel
struct TrappingStart {
    let length: Int
    private(set) var doubled: [Int]

    init(length: Int) {
        self.length = length
        doubled = (1...length).map { index in index * 2 }
    }

    @Action mutating func clear() throws {
        try #when(!doubled.isEmpty)
        doubled = []
    }
}


/// Neither a valid prefix nor a valid suffix can turn a fault during startup into a held report.
@TLAModel
struct BranchingStart {
    let order: [Int]
    private(set) var divisor: Int
    private(set) var quotient: Int

    init(order: [Int]) {
        self.order = order
        divisor = #anyOf(order)
        quotient = 1 / divisor
    }

    // Checking the first good root while still constructing its siblings would decide this claim.
    @Invariant var nonUnit: Bool { divisor != 1 }

    @Action mutating func clear() throws {
        try #when(quotient != 0)
        quotient = 0
    }
}

/// Two initial states: `pick == 0` evaluates and the constraint leaves it out; `pick == 1` overflows.
@TLAModel
struct InitialFailureBehindConstraint {
    private static let maximum = 9_223_372_036_854_775_807

    private(set) var pick: Int
    private(set) var total: Int

    init() {
        pick = #anyOf(0...1)
        total = pick + Self.maximum
    }

    @Action mutating func reset() throws {
        try #when(pick == 1)
        pick = 0
    }

    @Constraint var leavesOutTheGoodStart: Bool { pick == 1 }
}
