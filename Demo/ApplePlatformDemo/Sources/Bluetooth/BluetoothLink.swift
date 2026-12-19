import SwiftTLA
import SwiftTLAMacros

@Effects
public enum CentralEffect: Sendable {
    case startScanning, stopScanning
    /// Opens the connection that a device asked for. `connect` is a call on the central manager.
    case openConnection
    /// Tells the device that its connection is gone, or was refused. Wired to the device.
    case connectionsLost
}

@Effects
public enum DeviceEffect: Sendable {
    /// Asks the central to open a connection. Wired to the central.
    case requestLink
    case closeConnection, discoverServices
}

/// The central (the radio) and one device, checked together: one model that holds both as members.
///
/// The rule of the two: when the model is idle, a device that is not disconnected needs a powered radio.
/// The two models are also checked alone. Only together do they show a radio that goes away without telling the device.
@TLAModel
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

    @Child public private(set) var central = Central()
    @Child public private(set) var device = Device()

    // Every action of both members is an input, as CoreBluetooth or the user may cause it. Each wire holds two messages.
    @Wiring var wires: Wires<Self> {
        Wire(\.device, .requestLink, to: \.central, .linkRequested, capacity: 2)
        // A device that is already disconnected drops the notice.
        Wire(\.central, .connectionsLost, to: \.device, .disconnect, capacity: 2)
        Passthrough(\.central, .unknown)
        Passthrough(\.central, .poweredOn)
        Passthrough(\.central, .poweredOff)
        Passthrough(\.central, .resetting)
        Passthrough(\.central, .unsupported)
        Passthrough(\.central, .unauthorized)
        Passthrough(\.central, .startScan)
        Passthrough(\.central, .stopScan)
        Passthrough(\.central, .linkRequested)
        Passthrough(\.central, .startScanning)
        Passthrough(\.central, .stopScanning)
        Passthrough(\.central, .openConnection)
        Passthrough(\.device, .connect)
        Passthrough(\.device, .connected)
        Passthrough(\.device, .beginDiscovery)
        Passthrough(\.device, .finishDiscovery)
        Passthrough(\.device, .discoveryFailed)
        Passthrough(\.device, .cancelConnection)
        Passthrough(\.device, .disconnect)
        Passthrough(\.device, .closeConnection)
        Passthrough(\.device, .discoverServices)
    }

    @Invariant var liveDeviceNeedsRadio: Bool {
        !isIdle || device.phase == .disconnected || central.phase == .poweredOn || central.phase == .scanning
    }

    // The wires' fair delivery ensures that a refusal reaches the device.
    @Temporal var refusalArrives: TemporalProperty {
        .leadsTo(device.phase == .connecting && central.phase != .poweredOn && central.phase != .scanning,
                 device.phase == .disconnected || central.phase == .poweredOn || central.phase == .scanning)
    }

    @Reachable var canBrowseWhileScanning: Bool { device.phase == .ready && central.phase == .scanning }
}
