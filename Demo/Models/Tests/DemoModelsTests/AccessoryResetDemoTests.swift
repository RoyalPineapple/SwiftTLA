@testable import AccessoryReset
import Testing

/// The demo's buttons run the checked machine: they reach the bad state, and installing the notice repairs it.
struct AccessoryResetDemoTests {
    @Test("A reset without the notice leaves a connection the policy rejects, and installing the notice clears it")
    func buttonsReachTheFailureAndTheRepair() throws {
        var pair = try AccessoryResetPair(configuredWith: .init())
        #expect(pair.policyAccepts)
        try pair.send(.powerOn)
        try pair.send(.connect)
        try pair.send(.reset)
        #expect(!pair.hub.powered)
        #expect(pair.accessory.connected)
        #expect(!pair.policyAccepts)

        try pair.send(.installResetNotice)
        #expect(pair.hub.sendsResetNotice)
        #expect(!pair.accessory.connected)
        #expect(pair.policyAccepts)
        #expect(try !pair.isEnabled(.installResetNotice))
    }

    @Test("A request to a hub without power waits until the hub powers on")
    func requestWaitsForPower() throws {
        var pair = try AccessoryResetPair(configuredWith: .init())
        try pair.send(.connect)
        #expect(pair.accessory.connected)
        #expect(pair.hub.linkWaiting)
        #expect(!pair.policyAccepts)
        try pair.send(.powerOn)
        #expect(pair.hub.powered)
        #expect(!pair.hub.linkWaiting)
        #expect(pair.policyAccepts)
    }
}
