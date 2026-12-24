// Written by hand by the DESIGN.md rules from Lamp in ProcessBranch.swift and the wall `@Linked var lamp` in Room.
// The lamp has no actions: the door stays empty.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LampHarness {
    @Owned private(set) var lamp = Lamp()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Outputs(of: \Self.lamp)
    private mutating func lampSaid(_ output: Lamp.Output) {
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
