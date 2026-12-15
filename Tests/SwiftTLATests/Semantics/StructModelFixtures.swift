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
    let amounts = 1...2

    var tokens: [Holder: Int] = [.left: 0, .right: 0]

    @Action("Give") mutating func give(from giver: Holder) {
        require(tokens[giver]! > 0)
        let taker = oneOf(Set(Holder.allCases))
        require(taker != giver)
        require(tokens[taker]! < limit)
        tokens[giver] = tokens[giver]! - 1
        tokens[taker] = tokens[taker]! + 1
    }

    @Action("Mint", 1...2) mutating func mint(to holder: Holder, amount: Int) {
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
