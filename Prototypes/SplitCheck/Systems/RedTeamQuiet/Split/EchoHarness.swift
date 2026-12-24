// Written by hand by the DESIGN.md rules from Echo in Quiet.swift and the wall `@Linked var echo` in Caller.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct EchoHarness {
    // The action has no parameters, so its message would be an empty struct, which the gate refuses ("A struct of
    // values has at least one stored property"): the door holds `true` for each waiting message instead.
    @Owned private(set) var echo = Echo()
    private(set) var door: [Bool] = []
    private(set) var deliveredParity = false
    private(set) var senderBrokeAGuard = false

    @Action mutating func sendPing() throws {
        try #when(!senderBrokeAGuard && door.count < 1)
        door.append(true)
    }

    @Fair @Action mutating func deliver() throws {
        try #when(!senderBrokeAGuard && !door.isEmpty)
        echo.ping()
        door.remove(at: 0)
        deliveredParity = !deliveredParity
    }

    // ping() has no leading guards, so no message is ever refused: no setAsideRefused.

    @Outputs(of: \Self.echo)
    private mutating func echoSaid(_ output: Echo.Output) {
    }

    @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
    }
}
