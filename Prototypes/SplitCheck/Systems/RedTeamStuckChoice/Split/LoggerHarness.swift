// Written by hand by the DESIGN.md rules from Logger in StuckChoice.swift and the wall `@Linked var logger` in App.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LoggerHarness {
    // The action has no parameters, so its message would be an empty struct, which the gate refuses ("A struct of
    // values has at least one stored property"): the door holds `true` for each waiting message instead.
    @Owned private(set) var logger = Logger()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Action mutating func sendPoke() throws {
        try #when(!senderBrokeAGuard && door.count < 1)
        door.append(true)
    }

    @Fair @Action mutating func deliver() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        logger.poke()
        door.remove(at: 0)
        deliveredParity = !deliveredParity
    }

    @Outputs(of: \Self.logger)
    private mutating func loggerSaid(_ output: Logger.Output) {
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
