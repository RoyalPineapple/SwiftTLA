// Written by hand by the DESIGN.md rules from Walker in Refusal.swift, with Turnstile replaced by TurnstileStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WalkerWithTurnstileStandIn {
    @Linked var turnstile = TurnstileStandIn()
    private(set) var walked = false

    @Action mutating func walk() throws {
        try #when(!walked)
        walked = true
        try $turnstile.send(.push)
    }
}
