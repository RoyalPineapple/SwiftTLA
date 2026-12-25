import SwiftTLA
import SwiftTLAMacros

/// The two-phase handshake as a struct model: its `var`s are the state, its `@Action` methods the steps.
///
/// Hand count of its states: `p` and `c` each take 0 or 1, and the producer moves only when they are equal, the
/// consumer only when they differ, so the reachable pairs are (0,0), (1,0), (1,1), (0,1): 4 states, 4 transitions.
@TLAModel
struct StructHandshake {
    private(set) var p = 0
    private(set) var c = 0

    @TLAName("ProducerStep") @Action mutating func produce() throws {
        try #when(p == c)
        p = 1 - p
    }

    @TLAName("ConsumerStep") @Action mutating func consume() throws {
        try #when(p != c)
        c = 1 - c
    }

    @TLAName("Inv") @Invariant var inv: Bool {
        (0...1).contains(p) && (0...1).contains(c)
    }
}

/// A struct model with a configuration input, a constant, a parameter of a finite enum and a parameter with a
/// written domain, and a nondeterministic choice.
///
/// Hand count: `tokens` maps each of two holders to a count in 0...limit. `give` moves one token from one holder to
/// the other when the giver has one; `mint(amount)` adds 1 or 2 to the chosen holder without passing `limit`;
/// `burn` takes one token away. With limit 2 every pair in 0...2 x 0...2 is reachable from (0, 0): 9 states, and
/// `burn` keeps (2, 2) from deadlocking.
@TLAModel
struct StructTokens {
    enum Holder: CaseIterable, Sendable { case left, right }

    let limit: Int
    static let amounts = 1...2

    private(set) var tokens: [Holder: Int] = [.left: 0, .right: 0]

    @TLAName("Give") @Action mutating func give(from giver: Holder) throws {
        try #when(tokens[giver]! > 0)
        let taker = try #oneOf(Set(Holder.allCases))
        try #when(taker != giver)
        try #when(tokens[taker]! < limit)
        tokens[giver] = tokens[giver]! - 1
        tokens[taker] = tokens[taker]! + 1
    }

    @TLAName("Mint") @Action mutating func mint(to holder: Holder, @In(amounts) amount: Int) throws {
        try #when(tokens[holder]! + amount <= limit)
        tokens[holder] = tokens[holder]! + amount
    }

    @TLAName("Burn") @Action mutating func burn(from holder: Holder) throws {
        try #when(tokens[holder]! > 0)
        tokens[holder] = tokens[holder]! - 1
    }

    @TLAName("Bounded") @Invariant var bounded: Bool {
        tokens.keys.allSatisfy { tokens[$0]! >= 0 && tokens[$0]! <= limit }
    }
}

/// A parameter whose domain depends on the configuration: `@In(\Self.laterBallots)` names a computed property.
///
/// Hand count: `ballot` starts at 0 and `raise` moves it to any larger ballot in 1...maxBallot; `restart` takes the
/// last ballot back to 0, so it does not deadlock. With maxBallot 3 every ballot in 0...3 is reachable: 4 states.
@TLAModel
struct StructBallots {
    let maxBallot: Int
    var laterBallots: ClosedRange<Int> { 1...maxBallot }

    private(set) var ballot = 0

    @TLAName("Raise") @Action mutating func raise(@In(\Self.laterBallots) to next: Int) throws {
        try #when(next > ballot)
        ballot = next
    }

    @TLAName("Restart") @Action mutating func restart() throws {
        try #when(ballot == maxBallot)
        ballot = 0
    }

    @TLAName("Bounded") @Invariant var bounded: Bool {
        laterBallots.contains(ballot) || ballot == 0
    }
}

/// An `init` that sets a start from the configuration, a fair action and two temporal properties.
///
/// Hand count: `count` starts anywhere in 0...start and `tick` lowers it by one, so with start 3 the states are
/// 0, 1, 2, 3: 4 states. Weak fairness on `tick` makes every behaviour reach 0 (`Done`); every step lowers the count
/// (`Down`). `StructUnfairCountdown` is the same model without fairness, so a behaviour may stutter at 3 forever
/// and `Done` fails.
@TLAModel
struct StructCountdown {
    let start: Int
    private(set) var count: Int

    init(start: Int) {
        self.start = start
        count = #anyOf(0...start)
    }

    @Fair @TLAName("Tick") @Action mutating func tick() throws {
        try #when(count > 0)
        count = count - 1
    }

    @TLAName("Done") @Temporal var done: TemporalProperty { .eventually(count == 0) }

    @TLAName("Down") @Temporal var down: TemporalProperty {
        .alwaysStep(on: count) { old, new in new < old }
    }
}

@TLAModel
struct StructUnfairCountdown {
    let start: Int
    private(set) var count: Int

    init(start: Int) {
        self.start = start
        count = #anyOf(0...start)
    }

    @TLAName("Tick") @Action mutating func tick() throws {
        try #when(count > 0)
        count = count - 1
    }

    @TLAName("Done") @Temporal var done: TemporalProperty { .eventually(count == 0) }
}

/// The countdown with weak fairness on the whole model (TLA+ `WF_vars(Next)`): `Done` holds again.
@Fair
@TLAModel
struct StructNextFairCountdown {
    let start: Int
    private(set) var count: Int

    init(start: Int) {
        self.start = start
        count = #anyOf(0...start)
    }

    @TLAName("Tick") @Action mutating func tick() throws {
        try #when(count > 0)
        count = count - 1
    }

    @TLAName("Done") @Temporal var done: TemporalProperty { .eventually(count == 0) }
}

@SwiftTLAMacros.Fair @TLAModel
struct QualifiedNextFairCountdown {
    let start: Int
    private(set) var count: Int

    init(start: Int) {
        self.start = start
        count = #anyOf(0...start)
    }

    @TLAName("Tick") @Action mutating func tick() throws {
        try #when(count > 0)
        count = count - 1
    }

    @TLAName("Done") @Temporal var done: TemporalProperty { .eventually(count == 0) }
}

@TLAModel
struct HashCollisionCounter {
    private(set) var value = 0

    @TLAName("Advance") @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { value < 2 }
}

/// Counts through more values than an 8-bit fingerprint can tell apart, so a narrowed fingerprint merges states.
@TLAModel
struct WideCounter {
    private(set) var value = 0

    @TLAName("Advance") @Action mutating func advance() throws {
        try #when(value < 2_047)
        value += 1
    }
}

/// `#choose(from:) { }` is TLA+ `CHOOSE`: it must give the member TLC gives, whatever order the Swift set stores its
/// members in. TLC chooses the first satisfying member in its own value order, so over {2, 3, 5, 9} with `> 2` that
/// is 3.
@TLAModel
struct StructCanonicalChoice {
    let members: Set<Int>
    private(set) var chosen = 0

    @TLAName("Choose") @Action mutating func pick() throws {
        try #when(chosen == 0)
        chosen = #choose(from: members) { $0 > 2 }
    }
}

/// `#oneOf` in a step has one successor per member. A simulation picks among them by position, so the positions
/// must be the same for every instance of the same set, or one seed replays as different traces.
@TLAModel
struct StructCanonicalPick {
    let members: Set<Int>
    private(set) var picked = 0

    @TLAName("Pick") @Action mutating func pick() throws {
        try #when(picked == 0)
        let member = try #oneOf(members)
        picked = member
    }
}
