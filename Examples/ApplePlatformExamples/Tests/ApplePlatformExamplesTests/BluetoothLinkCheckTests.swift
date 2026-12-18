import Bluetooth
import SwiftTLATesting
import Testing

/// The central and one device, checked together as the members of `BluetoothLink`.
struct BluetoothLinkCheckTests {
    // A seeded bug to try (see Documentation/CheckingMachinesTogether.md for how members are checked together):
    // delete `effects.connectionsLost()` from the central's `resetting` step in BluetoothLink.swift.
    // Each model alone still passes. This check then fails on `liveDeviceNeedsRadio`: the radio turns on, the device
    // connects, its request is delivered, the radio resets, and the device keeps its connection.
    @Test("The central and a device together keep their rule, answer a refused request and reach their goals")
    func centralAndDeviceTogether() async throws {
        let report = try await #check(BluetoothLink.self, maximumStates: 10_000)
        #expect(report.outcome == .held)
        #expect(report.claims["liveDeviceNeedsRadio"] == .held)
        #expect(report.claims["refusalArrives"] == .held)
        #expect(report.claims["canBrowseWhileScanning"] == .reached)
        // The wires' own claims: no queue holds more than two messages, and the central takes every request.
        #expect(report.claims["NoQueueOverfill"] == .held)
        // Each member's goal, reported under its role.
        #expect(report.claims["central.canScan"] == .reached)
        #expect(report.claims["device.canBrowseServices"] == .reached)
    }
}
