// Written by hand by the DESIGN.md rules from Coin in Reachable.swift.
//   dropped bent: never leaves in an output; tested at Reachable.swift:23 -> free choice
//   dropped flips: never leaves in an output; Reachable.swift:20-22 `if flips < 2 { flips += 1 }` removed (both branches empty)
//   Coin's claims are not copied
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CoinStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case heads
        case tails
    }

    @Action mutating func flip() throws {
        if try #oneOf([true, false]) {  // Reachable.swift:23 bent
            outputs.tails()
        } else {
            outputs.heads()
        }
    }
}
