// Written by hand by the DESIGN.md rules from Relay in Pending.swift and the wall `@Linked var relay` in Source.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RelayHarness {
    // `forward()` has no parameters, so its message would be an empty struct, which the gate refuses: the door holds
    // `true` for each waiting message instead.
    @Owned private(set) var relay = Relay()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Action mutating func sendForward() throws {
        try #when(!senderBrokeAGuard && door.count < 1)
        door.append(true)
    }

    @Fair @Action mutating func deliver() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        try relay.forward()
        door.remove(at: 0)
        deliveredParity = !deliveredParity
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
