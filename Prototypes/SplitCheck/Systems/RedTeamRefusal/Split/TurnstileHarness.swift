// Written by hand by the DESIGN.md rules from Turnstile in Refusal.swift and the wall `@Linked var turnstile`.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TurnstileHarness {
    // The action has no parameters, so its message would be an empty struct, which the gate refuses ("A struct of
    // values has at least one stored property"): the door holds `true` for each waiting message instead.
    @Owned private(set) var turnstile = Turnstile()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Action mutating func sendPush() throws {
        try #when(!senderBrokeAGuard && door.count < 1)
        door.append(true)
    }

    @Fair @Action mutating func deliver() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        try #when(turnstile.unlocked)
        try turnstile.push()
        door.remove(at: 0)
        deliveredParity = !deliveredParity
    }

    @Fair @Action mutating func setAsideRefused() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        try #when(!turnstile.unlocked)
        senderBrokeAGuard = true
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
