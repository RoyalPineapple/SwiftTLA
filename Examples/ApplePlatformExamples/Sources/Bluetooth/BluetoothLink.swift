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
public enum BluetoothLink {
    @TLAModel
    public enum Central {
        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn, scanning

            public static var defaultValue: Self { .unknown }
            public static let finiteValues = allCases
        }

        public struct State {
            public var phase: Phase = Phase.unknown
        }

        public enum Action: String, CaseIterable, Sendable {
            case unknown, poweredOn, poweredOff, resetting, unsupported, unauthorized, startScan, stopScan
            /// A device asks for a connection.
            case linkRequested
        }

        public static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: CentralEffect.self) { state, effects in
                // Each step that leaves the powered phases tells the device.
                Do(Action.unknown, when: state.phase != .unknown) {
                    state.phase.set(Phase.unknown)
                    effects.connectionsLost()
                }
                Do(Action.poweredOn, when: state.phase != .poweredOn && state.phase != .scanning) {
                    state.phase.set(Phase.poweredOn)
                }
                Do(Action.poweredOff, when: state.phase != .poweredOff) {
                    state.phase.set(Phase.poweredOff)
                    effects.connectionsLost()
                }
                Do(Action.resetting, when: state.phase != .resetting) {
                    state.phase.set(Phase.resetting)
                    effects.connectionsLost()
                }
                Do(Action.unsupported, when: state.phase != .unsupported) {
                    state.phase.set(Phase.unsupported)
                    effects.connectionsLost()
                }
                Do(Action.unauthorized, when: state.phase != .unauthorized) {
                    state.phase.set(Phase.unauthorized)
                    effects.connectionsLost()
                }
                Do(Action.startScan, when: state.phase == .poweredOn) {
                    state.phase.set(Phase.scanning)
                    effects.startScanning()
                }
                Do(Action.stopScan, when: state.phase == .scanning) {
                    state.phase.set(Phase.poweredOn)
                    effects.stopScanning()
                }
                // The answer to a device. Radio on: open the connection. Radio off: refuse.
                Do(Action.linkRequested) {
                    If(state.phase == .poweredOn || state.phase == .scanning) {
                        effects.openConnection()
                    } else: {
                        effects.connectionsLost()
                    }
                }

                Reachable("canScan") { state.phase == .scanning }
            }
        }
    }

    @TLAModel
    public enum Device {
        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case disconnected, connecting, connected, discovering, ready, disconnecting
            public static var defaultValue: Self { .disconnected }
            public static let finiteValues = allCases
        }

        public struct State {
            public var phase: Phase = Phase.disconnected
        }

        public enum Action: String, CaseIterable, Sendable {
            case connect, connected, beginDiscovery, finishDiscovery, discoveryFailed, cancelConnection, disconnect
        }

        public static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeviceEffects.self) { state, effects in
                Do(Action.connect, when: state.phase == .disconnected) {
                    state.phase.set(Phase.connecting)
                    effects.requestLink()
                }
                Do(Action.connected, when: state.phase == .connecting) {
                    state.phase.set(Phase.connected)
                }
                Do(Action.beginDiscovery, when: state.phase == .connected) {
                    state.phase.set(Phase.discovering)
                    effects.discoverServices()
                }
                Do(Action.finishDiscovery, when: state.phase == .discovering) {
                    state.phase.set(Phase.ready)
                }
                Do(Action.discoveryFailed, when: state.phase == .discovering) {
                    state.phase.set(Phase.connected)
                }
                Do(Action.cancelConnection, when: state.phase != .disconnected && state.phase != .disconnecting) {
                    state.phase.set(Phase.disconnecting)
                    effects.closeConnection()
                }
                Do(Action.disconnect, when: state.phase != .disconnected) {
                    state.phase.set(Phase.disconnected)
                }

                Reachable("canBrowseServices") { state.phase == .ready }
            }
        }
    }

    public static var spec: TLASpec {
        #spec(running: Central.self, Device.self) { central, device, link in
            // Device to central: the request.
            Deliver(device.effects.requestLink, to: central, as: .linkRequested)
            // Central to device: the answer "no", and the news "the radio is gone".
            // A device that is already disconnected drops it.
            Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)

            let radioOn = central.state.phase == .poweredOn || central.state.phase == .scanning
            let live = device.state.phase != .disconnected

            Always("LiveDeviceNeedsRadio") { !link.isQuiet || !live || radioOn }
            // Every refused request is answered. This needs fair delivery, which a pair has by default.
            LeadsTo("RefusalArrives", device.state.phase == .connecting && !radioOn, !live || radioOn)
            Reachable("canBrowseWhileScanning") {
                device.state.phase == .ready && central.state.phase == .scanning
            }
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
