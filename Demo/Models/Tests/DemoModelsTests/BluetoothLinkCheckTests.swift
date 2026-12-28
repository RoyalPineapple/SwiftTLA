import Bluetooth
import SwiftTLATesting
import Testing

/// The central and one device, checked together as the members of `BluetoothLink`.
struct BluetoothLinkCheckTests {
    // After a connection, resetting the radio must also disconnect the device.
    // Only the composed model can check liveDeviceNeedsRadio across both members.
    @Test("The central and a device together keep their rule, answer a refused request and reach their goals")
    func centralAndDeviceTogether() async throws {
        let report = try await #check(BluetoothLink.self, maximumStates: 10_000)
        #expect(report.outcome == .held)
        #expect(report.claims["liveDeviceNeedsRadio"] == .held)
        #expect(report.claims["refusalArrives"] == .held)
        #expect(report.claims["canBrowseWhileScanning"] == .reached)
        // Each member's goal, reported under its role.
        #expect(report.claims["central.canScan"] == .reached)
        #expect(report.claims["device.canBrowseServices"] == .reached)
    }
}
