import SwiftTLA

// The machines the Bluetooth apps run: one central, and one device for each peripheral found.
// `LiveConfigurationSessionTests` runs a session on the same two machines.

extension BluetoothLink.Central.Machine {
    public static func live() throws -> BluetoothLink.Central.Machine { try makeMachine() }
}

extension BluetoothLink.Device.Machine {
    public static func live() throws -> BluetoothLink.Device.Machine { try makeMachine() }
}
