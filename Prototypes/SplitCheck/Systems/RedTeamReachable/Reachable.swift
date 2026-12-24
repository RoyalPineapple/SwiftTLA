import SwiftTLA
import SwiftTLAMacros

// Attack on the claim table: a `@Reachable` claim is not a safety claim. Each piece adds behaviours (the stand-in
// adds free choices, the harness adds senders), and an added behaviour can reach a state the real system never
// reaches, so each piece can say "reached" (held) where the full check says "not reached" (violated).

@TLAModel
struct Coin {
    @Outputs
    enum Output: Hashable, Sendable {
        case heads
        case tails
    }

    private(set) var bent = true
    private(set) var flips = 0

    @Action mutating func flip() {
        if flips < 2 {
            flips += 1
        }
        if bent {
            outputs.tails()
        } else {
            outputs.heads()
        }
    }

    /// Checked on the coin's side. The player tosses once, so never reached in full; the harness sends twice.
    @Reachable var flippedTwice: Bool { flips == 2 }
}

@TLAModel
struct Player {
    @Linked var coin = Coin()
    private(set) var tossed = false
    private(set) var sawHeads = false

    @Action mutating func toss() throws {
        try #when(!tossed)
        tossed = true
        try $coin.send(.flip)
    }

    @Outputs(of: \Self.$coin)
    private mutating func coinSaid(_ output: Coin.Output) {
        switch output {
        case .heads: sawHeads = true
        case .tails: break
        }
    }

    /// Checked on the player's side. The bent coin never shows heads, so never reached in full; the stand-in does.
    @Reachable var headsCanShow: Bool { sawHeads }
}
