// Written by hand by the DESIGN.md rules from Pantry in Choice.swift and the wall `@Linked var pantry` in Cook.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PantryHarness {
    // The action has no parameters, so its message would be an empty struct, which the gate refuses ("A struct of
    // values has at least one stored property"): the door holds `true` for each waiting message instead.
    @Owned private(set) var pantry = Pantry()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Action mutating func sendTake() throws {
        try #when(!senderBrokeAGuard && door.count < 1)
        door.append(true)
    }

    @Fair @Action mutating func deliver() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        try pantry.take()
        door.remove(at: 0)
        deliveredParity = !deliveredParity
    }

    // take() has no leading `#when`, so there is no setAsideRefused.

    @Outputs(of: \Self.pantry)
    private mutating func pantrySaid(_ output: Pantry.Output) {
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
