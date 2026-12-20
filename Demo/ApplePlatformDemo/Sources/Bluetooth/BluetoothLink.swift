import SwiftTLA
import SwiftTLAMacros

@Effects
public enum CentralEffect: Sendable {
    case startScanning, stopScanning
    /// Opens the connection that a device asked for. `connect` is a call on the central manager.
    case openConnection
    /// Tells the device that its connection is gone, or was refused. `BluetoothLink` hands it to the device.
    case connectionsLost
}

@Effects
public enum DeviceEffect: Sendable {
    /// Asks the central to open a connection. `BluetoothLink` hands it to the central.
    case requestLink
    case closeConnection, discoverServices
}

/// What leaves `BluetoothLink`: the calls on CoreBluetooth that the central and the device ask for.
@Effects
public enum BluetoothLinkEffect: Sendable {
    case startScanning, stopScanning, openConnection, closeConnection, discoverServices
}

/// The central (the radio) and one device, checked together: one model that holds both as members.
///
/// The rule of the two: a device that is not disconnected needs a powered radio.
/// The two models are also checked alone. Only together do they show a radio that goes away without telling the device.
@TLAModel(effects: BluetoothLinkEffect.self)
public struct BluetoothLink {
    @TLAModel(effects: CentralEffect.self)
    public struct Central {
        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn, scanning

            public static var defaultValue: Self { .unknown }
            public static let finiteValues = allCases
        }

        fileprivate(set) public var phase: Phase = Phase.unknown

        @Action mutating func unknown() throws {
            try #when(phase != .unknown)
            phase = .unknown
            effects.connectionsLost()
        }

        @Action mutating func poweredOn() throws {
            try #when(phase != .poweredOn && phase != .scanning)
            phase = .poweredOn
        }

        @Action mutating func poweredOff() throws {
            try #when(phase != .poweredOff)
            phase = .poweredOff
            effects.connectionsLost()
        }

        @Action mutating func resetting() throws {
            try #when(phase != .resetting)
            phase = .resetting
            effects.connectionsLost()
        }

        @Action mutating func unsupported() throws {
            try #when(phase != .unsupported)
            phase = .unsupported
            effects.connectionsLost()
        }

        @Action mutating func unauthorized() throws {
            try #when(phase != .unauthorized)
            phase = .unauthorized
            effects.connectionsLost()
        }

        @Action mutating func startScan() throws {
            try #when(phase == .poweredOn)
            phase = .scanning
            effects.startScanning()
        }

        @Action mutating func stopScan() throws {
            try #when(phase == .scanning)
            phase = .poweredOn
            effects.stopScanning()
        }

        @Action mutating func linkRequested() {
            if phase == .poweredOn || phase == .scanning {
                effects.openConnection()
            } else {
                effects.connectionsLost()
            }
        }

        @Reachable var canScan: Bool { phase == .scanning }
    }

    @TLAModel(effects: DeviceEffect.self)
    public struct Device {
        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case disconnected, connecting, connected, discovering, ready, disconnecting
            public static var defaultValue: Self { .disconnected }
            public static let finiteValues = allCases
        }

        fileprivate(set) public var phase: Phase = Phase.disconnected

        @Action mutating func connect() throws {
            try #when(phase == .disconnected)
            phase = .connecting
            effects.requestLink()
        }

        @Action mutating func connected() throws {
            try #when(phase == .connecting)
            phase = .connected
        }

        @Action mutating func beginDiscovery() throws {
            try #when(phase == .connected)
            phase = .discovering
            effects.discoverServices()
        }

        @Action mutating func finishDiscovery() throws {
            try #when(phase == .discovering)
            phase = .ready
        }

        @Action mutating func discoveryFailed() throws {
            try #when(phase == .discovering)
            phase = .connected
        }

        @Action mutating func cancelConnection() throws {
            try #when(phase != .disconnected && phase != .disconnecting)
            phase = .disconnecting
            effects.closeConnection()
        }

        @Action mutating func disconnect() throws {
            try #when(phase != .disconnected)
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
    private mutating func centralSaid(_ output: CentralEffect) throws {
        switch output {
        case .startScanning: effects.startScanning()
        case .stopScanning: effects.stopScanning()
        case .openConnection: effects.openConnection()
        // A device that is already disconnected has nothing to drop.
        case .connectionsLost: if device.phase != .disconnected { try device.disconnect() }
        }
    }

    @Outputs(of: \Self.device)
    private mutating func deviceSaid(_ output: DeviceEffect) {
        switch output {
        case .requestLink: central.linkRequested()
        case .closeConnection: effects.closeConnection()
        case .discoverServices: effects.discoverServices()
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
