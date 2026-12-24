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

    @Test("A request to a hub without power waits on its wire until the hub powers on")
    func requestWaitsForPower() throws {
        // The pair holds the hub as an @Owned member, so a hub without power refuses the request inside the connect
        // step. The request waits only once the hub is @Linked, which needs the linked runtime of PR 595.
        withKnownIssue("The hub is owned, so a connect to a hub without power is refused (PR 595)") {
            var demo = try AccessoryResetDemo()
            try demo.send(.connect)
            #expect(try demo.pair.accessory.connected)
            #expect(try !demo.policyAccepts)
            try demo.send(.powerOn)
            #expect(try demo.pair.hub.powered)
            #expect(try demo.policyAccepts)
        }
    }
}
