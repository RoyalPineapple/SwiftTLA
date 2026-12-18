import SwiftTLA
import SwiftTLAMacros

@TLAEffects
public enum CentralEffect: Sendable {
    case startScanning, stopScanning
    /// Opens the connection that a device asked for. `connect` is a call on the central manager.
    case openConnection
    /// Tells the device that its connection is gone, or was refused. Wired to the device.
    case connectionsLost
}

@TLAEffects
@MainActor
public protocol DeviceEffects: Sendable {
    /// Asks the central to open a connection. Wired to the central.
    func requestLink()
    func closeConnection()
    func discoverServices()
}

/// The central (the radio) and one device, checked together.
///
/// The rule of the pair: when no message waits, a device that is not disconnected needs a powered radio.
/// The two models are also checked alone. Only the pair sees a radio that goes away without telling the device.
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

        @Action("unknown") mutating func unknown() throws {
            try require(phase != .unknown)
            phase = .unknown
            effects.connectionsLost()
        }

        @Action("poweredOn") mutating func poweredOn() throws {
            try require(phase != .poweredOn && phase != .scanning)
            phase = .poweredOn
        }

        @Action("poweredOff") mutating func poweredOff() throws {
            try require(phase != .poweredOff)
            phase = .poweredOff
            effects.connectionsLost()
        }

        @Action("resetting") mutating func resetting() throws {
            try require(phase != .resetting)
            phase = .resetting
            effects.connectionsLost()
        }

        @Action("unsupported") mutating func unsupported() throws {
            try require(phase != .unsupported)
            phase = .unsupported
            effects.connectionsLost()
        }

        @Action("unauthorized") mutating func unauthorized() throws {
            try require(phase != .unauthorized)
            phase = .unauthorized
            effects.connectionsLost()
        }

        @Action("startScan") mutating func startScan() throws {
            try require(phase == .poweredOn)
            phase = .scanning
            effects.startScanning()
        }

        @Action("stopScan") mutating func stopScan() throws {
            try require(phase == .scanning)
            phase = .poweredOn
            effects.stopScanning()
        }

        @Action("linkRequested") mutating func linkRequested() {
            if phase == .poweredOn || phase == .scanning {
                effects.openConnection()
            } else {
                effects.connectionsLost()
            }
        }

        @Reachable("canScan") var canScan: Bool { phase == .scanning }
    }

    @TLAModel(effects: DeviceEffects.self)
    public struct Device {
        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case disconnected, connecting, connected, discovering, ready, disconnecting
            public static var defaultValue: Self { .disconnected }
            public static let finiteValues = allCases
        }

        fileprivate(set) public var phase: Phase = Phase.disconnected

        @Action("connect") mutating func connect() throws {
            try require(phase == .disconnected)
            phase = .connecting
            effects.requestLink()
        }

        @Action("connected") mutating func connected() throws {
            try require(phase == .connecting)
            phase = .connected
        }

        @Action("beginDiscovery") mutating func beginDiscovery() throws {
            try require(phase == .connected)
            phase = .discovering
            effects.discoverServices()
        }

        @Action("finishDiscovery") mutating func finishDiscovery() throws {
            try require(phase == .discovering)
            phase = .ready
        }

        @Action("discoveryFailed") mutating func discoveryFailed() throws {
            try require(phase == .discovering)
            phase = .connected
        }

        @Action("cancelConnection") mutating func cancelConnection() throws {
            try require(phase != .disconnected && phase != .disconnecting)
            phase = .disconnecting
            effects.closeConnection()
        }

        @Action("disconnect") mutating func disconnect() throws {
            try require(phase != .disconnected)
            phase = .disconnected
        }

        @Reachable("canBrowseServices") var canBrowseServices: Bool { phase == .ready }
    }

    @PairBuilder
    static func pair(central: MachineInPair<Central>, device: MachineInPair<Device>, link: PairLink) -> [any PairComponent] {
        Deliver(device.effects.requestLink, to: central, as: .linkRequested)
        // A device that is already disconnected drops the notice.
        Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)

        let radioOn = central.state.phase == .poweredOn || central.state.phase == .scanning
        let live = device.state.phase != .disconnected

        Always("LiveDeviceNeedsRadio") { !link.isQuiet || !live || radioOn }
        // The pair's fair delivery ensures that a refusal reaches the device.
        LeadsTo("RefusalArrives", device.state.phase == .connecting && !radioOn, !live || radioOn)
        Reachable("canBrowseWhileScanning") {
            device.state.phase == .ready && central.state.phase == .scanning
        }
    }
}

public enum BluetoothChecks {
    public static let scanning = BluetoothLink.Machine.ValidationScenario.run(
        "scanning", checking: [.central_canScan]
    )
    public static let serviceDiscovery = BluetoothLink.Machine.ValidationScenario.run(
        "serviceDiscovery", checking: [.device_canBrowseServices]
    )
    /// The pair: its rule, the two built-in checks, the answer to a refused request, and a goal of both models.
    public static let link = BluetoothLink.Machine.ValidationScenario.run(
        "link", checking: [
            .LiveDeviceNeedsRadio, .NoUnacceptedMessage, .NoQueueOverfill, .RefusalArrives, .canBrowseWhileScanning
        ]
    )
}
