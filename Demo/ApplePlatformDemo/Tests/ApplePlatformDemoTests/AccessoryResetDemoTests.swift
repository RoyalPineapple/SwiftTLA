@testable import AccessoryReset
import Testing

/// The demo's buttons run the checked machine: they reach the bad state, and installing the notice repairs it.
struct AccessoryResetDemoTests {
    @Test("A reset without the notice leaves a connection the policy rejects, and installing the notice clears it")
    func buttonsReachTheFailureAndTheRepair() throws {
        var demo = try AccessoryResetDemo()
        #expect(try demo.policyAccepts)
        try demo.send(.powerOn)
        try demo.send(.connect)
        try demo.send(.reset)
        #expect(try !demo.pair.hub.powered)
        #expect(try demo.pair.accessory.connected)
        #expect(try !demo.policyAccepts)

        try demo.send(.installResetNotice)
        #expect(try demo.pair.hub.sendsResetNotice)
        #expect(try !demo.pair.accessory.connected)
        #expect(try demo.policyAccepts)
        #expect(!demo.canSend(.installResetNotice))
    }

    @Test("A request to a hub without power waits until the hub powers on")
    func requestWaitsForPower() throws {
        var demo = try AccessoryResetDemo()
        try demo.send(.connect)
        #expect(try demo.pair.accessory.connected)
        #expect(try demo.pair.hub.linkWaiting)
        #expect(try !demo.policyAccepts)
        try demo.send(.powerOn)
        #expect(try demo.pair.hub.powered)
        #expect(try !demo.pair.hub.linkWaiting)
        #expect(try demo.policyAccepts)
    }
}
