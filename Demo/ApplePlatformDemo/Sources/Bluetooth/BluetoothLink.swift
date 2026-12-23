import SwiftTLA
import SwiftTLAMacros

// The Bluetooth radio and one peripheral as SwiftTLA models, checked alone and together in `BluetoothLink`.
// CoreBluetooth callbacks and user taps arrive as actions; the outputs ask for CoreBluetooth calls.

/// The central (the radio) and one device, checked together: one model that holds both as members.
///
/// The rule of the two: a device that is not disconnected needs a powered radio.
/// The two models are also checked alone. Only together do they show a radio that goes away without telling the device.
@TLAModel
public struct BluetoothLink {
    /// What leaves `BluetoothLink`: the calls on CoreBluetooth that the central and the device ask for.
    @Outputs
    public enum Output: Sendable {
        case startScanning, stopScanning, openConnection, closeConnection, discoverServices
    }

    @TLAModel
    public struct Central {
        @Outputs
        public enum Output: Sendable {
            case startScanning, stopScanning
            /// Opens the connection that a device asked for. `connect` is a call on the central manager.
            case openConnection
            /// Tells the device that its connection is gone, or was refused. `BluetoothLink` hands it to the device.
            case connectionsLost
        }

        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn, scanning

            public static var defaultValue: Self { .unknown }
            public static let finiteValues = allCases
        }

        fileprivate(set) public var phase: Phase = Phase.unknown

        @Action mutating func unknown() throws {
            try #when(phase != .unknown, "Bluetooth is already unknown")
            phase = .unknown
            outputs.connectionsLost()
        }

        @Action mutating func poweredOn() throws {
            try #when(phase != .poweredOn && phase != .scanning, "Bluetooth is already on")
            phase = .poweredOn
        }

        @Action mutating func poweredOff() throws {
            try #when(phase != .poweredOff, "Bluetooth is already off")
            phase = .poweredOff
            outputs.connectionsLost()
        }

        @Action mutating func resetting() throws {
            try #when(phase != .resetting, "Bluetooth is already resetting")
            phase = .resetting
            outputs.connectionsLost()
        }

        @Action mutating func unsupported() throws {
            try #when(phase != .unsupported, "Bluetooth is already unsupported")
            phase = .unsupported
            outputs.connectionsLost()
        }

        @Action mutating func unauthorized() throws {
            try #when(phase != .unauthorized, "Bluetooth is already unauthorized")
            phase = .unauthorized
            outputs.connectionsLost()
        }

        @Action mutating func startScan() throws {
            try #when(phase == .poweredOn, "Scan only while Bluetooth is on and idle")
            phase = .scanning
            outputs.startScanning()
        }

        @Action mutating func stopScan() throws {
            try #when(phase == .scanning, "Not scanning")
            phase = .poweredOn
            outputs.stopScanning()
        }

        @Action mutating func linkRequested() {
            if phase == .poweredOn || phase == .scanning {
                outputs.openConnection()
            } else {
                outputs.connectionsLost()
            }
        }

        @Reachable var canScan: Bool { phase == .scanning }
    }

    @TLAModel
    public struct Device {
        @Outputs
        public enum Output: Sendable {
            /// Asks the central to open a connection. `BluetoothLink` hands it to the central.
            case requestLink
            case closeConnection, discoverServices
        }

        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case disconnected, connecting, connected, discovering, ready, disconnecting
            public static var defaultValue: Self { .disconnected }
            public static let finiteValues = allCases
        }

        fileprivate(set) public var phase: Phase = Phase.disconnected

        @Action mutating func connect() throws {
            try #when(phase == .disconnected, "Already connecting or connected")
            phase = .connecting
            outputs.requestLink()
        }

        @Action mutating func connected() throws {
            try #when(phase == .connecting, "Not connecting")
            phase = .connected
        }

        @Action mutating func beginDiscovery() throws {
            try #when(phase == .connected, "Not connected")
            phase = .discovering
            outputs.discoverServices()
        }

        @Action mutating func finishDiscovery() throws {
            try #when(phase == .discovering, "Not discovering services")
            phase = .ready
        }

        @Action mutating func discoveryFailed() throws {
            try #when(phase == .discovering, "Not discovering services")
            phase = .connected
        }

        @Action mutating func cancelConnection() throws {
            try #when(phase != .disconnected && phase != .disconnecting, "Nothing to cancel")
            phase = .disconnecting
            outputs.closeConnection()
        }

        @Action mutating func disconnect() throws {
            try #when(phase != .disconnected, "Already disconnected")
            phase = .disconnected
        }

        @Reachable var canBrowseServices: Bool { phase == .ready }
    }

    @Owned public private(set) var central = Central()
    @Owned public private(set) var device = Device()

    // Every action of both members is an input, as CoreBluetooth or the user may cause it.
    @Action mutating func unknown() throws {
        try central.unknown()
    }

    @Action mutating func poweredOn() throws {
        try central.poweredOn()
    }

    @Action mutating func poweredOff() throws {
        try central.poweredOff()
    }

    @Action mutating func resetting() throws {
        try central.resetting()
    }

    @Action mutating func unsupported() throws {
        try central.unsupported()
    }

    @Action mutating func unauthorized() throws {
        try central.unauthorized()
    }

    @Action mutating func startScan() throws {
        try central.startScan()
    }

    @Action mutating func stopScan() throws {
        try central.stopScan()
    }

    @Action mutating func linkRequested() {
        central.linkRequested()
    }

    @Action mutating func connect() throws {
        try device.connect()
    }

    @Action mutating func connected() throws {
        try device.connected()
    }

    @Action mutating func beginDiscovery() throws {
        try device.beginDiscovery()
    }

    @Action mutating func finishDiscovery() throws {
        try device.finishDiscovery()
    }

    @Action mutating func discoveryFailed() throws {
        try device.discoveryFailed()
    }

    @Action mutating func cancelConnection() throws {
        try device.cancelConnection()
    }

    @Action mutating func disconnect() throws {
        try device.disconnect()
    }

    /// A device's request reaches the central inside the device's step: the central opens the connection or refuses.
    @Outputs(of: \Self.central)
    private mutating func centralSaid(_ output: Central.Output) throws {
        switch output {
        case .startScanning: outputs.startScanning()
        case .stopScanning: outputs.stopScanning()
        case .openConnection: outputs.openConnection()
        // A device that is already disconnected has nothing to drop.
        case .connectionsLost: if device.phase != .disconnected { try device.disconnect() }
        }
    }

    @Outputs(of: \Self.device)
    private mutating func deviceSaid(_ output: Device.Output) {
        switch output {
        case .requestLink: central.linkRequested()
        case .closeConnection: outputs.closeConnection()
        case .discoverServices: outputs.discoverServices()
        }
    }

    @Invariant var liveDeviceNeedsRadio: Bool {
        device.phase == .disconnected || central.phase == .poweredOn || central.phase == .scanning
    }

    /// A refusal reaches the device inside the step that refuses: no device is left connecting to a radio that is off.
    @Invariant var refusalArrives: Bool {
        device.phase != .connecting || central.phase == .poweredOn || central.phase == .scanning
    }

    @Reachable var canBrowseWhileScanning: Bool { device.phase == .ready && central.phase == .scanning }
}
