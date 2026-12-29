import SwiftTLA

// The machines the Bluetooth apps run: one central, and one device for each peripheral found.
// `LiveConfigurationSessionTests` runs a session on the same two machines.

extension BluetoothLink.Central {
    public static func live() throws -> BluetoothLink.Central { try makeMachine() }
}

extension BluetoothLink.Device {
    public static func live() throws -> BluetoothLink.Device { try makeMachine() }
}
