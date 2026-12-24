// Written by hand by the DESIGN.md rules from Bell in Outbox.swift and the wall `@Linked var bell` in Ringer.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BellHarness {
    // The action has no parameters, so its message would be an empty struct, which the gate refuses ("A struct of
    // values has at least one stored property"): the door holds `true` for each waiting message instead.
    @Owned private(set) var bell = Bell()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Action mutating func sendPress() throws {
        try #when(!senderBrokeAGuard && door.count < 1)
        door.append(true)
    }

    @Fair @Action mutating func deliver() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        try #when(bell.presses < 2)
        try bell.press()
        door.remove(at: 0)
        deliveredParity = !deliveredParity
    }

    @Fair @Action mutating func setAsideRefused() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        try #when(!(bell.presses < 2))
        senderBrokeAGuard = true
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: Bell.Output) {
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
