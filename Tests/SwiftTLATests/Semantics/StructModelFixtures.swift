import SwiftTLA
import SwiftTLAMacros

/// The two-phase handshake as a struct model: its `var`s are the state, its `@Action` methods the steps.
///
/// Hand count of its states: `p` and `c` each take 0 or 1, and the producer moves only when they are equal, the
/// consumer only when they differ, so the reachable pairs are (0,0), (1,0), (1,1), (0,1): 4 states, 4 transitions.
@TLAModel
struct StructHandshake {
    var p = 0
    var c = 0

    @Action("ProducerStep") mutating func produce() {
        require(p == c)
        p = 1 - p
    }

    @Action("ConsumerStep") mutating func consume() {
        require(p != c)
        c = 1 - c
    }

    @Invariant("Inv") var inv: Bool {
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

    var tokens: [Holder: Int] = [.left: 0, .right: 0]

    @Action("Give") mutating func give(from giver: Holder) {
        require(tokens[giver]! > 0)
        let taker = oneOf(Set(Holder.allCases))
        require(taker != giver)
        require(tokens[taker]! < limit)
        tokens[giver] = tokens[giver]! - 1
        tokens[taker] = tokens[taker]! + 1
    }

    @Action("Mint") mutating func mint(to holder: Holder, @In(amounts) amount: Int) {
        require(tokens[holder]! + amount <= limit)
        tokens[holder] = tokens[holder]! + amount
    }

    @Action("Burn") mutating func burn(from holder: Holder) {
        require(tokens[holder]! > 0)
        tokens[holder] = tokens[holder]! - 1
    }

    @Invariant("Bounded") var bounded: Bool {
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

    var ballot = 0

    @Action("Raise") mutating func raise(@In(\Self.laterBallots) to next: Int) {
        require(next > ballot)
        ballot = next
    }

    @Action("Restart") mutating func restart() {
        require(ballot == maxBallot)
        ballot = 0
    }

    @Invariant("Bounded") var bounded: Bool {
        laterBallots.contains(ballot) || ballot == 0
    }
}
