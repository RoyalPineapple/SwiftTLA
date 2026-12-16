# Bluetooth sketch for "check two machines together"

This was the sketch for [the proposal](CheckingMachinesTogether.md), written before the language had `running:`, `Deliver`, `link` and `unaccepted:`.
The current [BluetoothLink example](../../Examples/ApplePlatformExamples/Sources/Bluetooth/BluetoothLink.swift) uses nested struct models and a typed `@PairBuilder` method. One `linkRequested` action selects its reply. The comments marked CHANGE in the historical sketch describe its differences from the former `BluetoothModel.swift` and `PeripheralModel.swift`.

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAEffects
public enum CentralEffect: Sendable {
    case startScanning, stopScanning
    case openConnection      // CHANGE: moved here. `connect` is a call on the central manager.
    case connectionsLost     // CHANGE: new, wired to the device.
}

@TLAEffects
@MainActor
public protocol DeviceEffects: Sendable {
    func requestLink()       // CHANGE: was openConnection. Now wired to the central.
    func closeConnection()
    func discoverServices()
}

@TLAModel
public enum BluetoothLink {
    @TLAModel
    public enum Central {
        public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn, scanning
            public static var defaultValue: Self { .unknown }
            public static let finiteValues = allCases
        }
        public struct State { public var phase: Phase = Phase.unknown }
        public enum Action: String, CaseIterable, Sendable {
            case unknown, poweredOn, poweredOff, resetting, unsupported, unauthorized, startScan, stopScan
            case linkRequested   // CHANGE: new, arrives from the device.
        }

        public static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: CentralEffect.self) { state, effects in
                // CHANGE: each step that can leave the powered phases tells the device.
                Do(Action.unknown, when: state.phase != .unknown) {
                    state.phase.set(Phase.unknown); effects.connectionsLost()
                }
                Do(Action.poweredOff, when: state.phase != .poweredOff) {
                    state.phase.set(Phase.poweredOff); effects.connectionsLost()
                }
                Do(Action.resetting, when: state.phase != .resetting) {
                    state.phase.set(Phase.resetting); effects.connectionsLost()   // THE SEED deletes this call.
                }
                Do(Action.unsupported, when: state.phase != .unsupported) {
                    state.phase.set(Phase.unsupported); effects.connectionsLost()
                }
                Do(Action.unauthorized, when: state.phase != .unauthorized) {
                    state.phase.set(Phase.unauthorized); effects.connectionsLost()
                }
                Do(Action.poweredOn, when: state.phase != .poweredOn && state.phase != .scanning) {
                    state.phase.set(Phase.poweredOn)
                }
                Do(Action.startScan, when: state.phase == .poweredOn) {
                    state.phase.set(Phase.scanning); effects.startScanning()
                }
                Do(Action.stopScan, when: state.phase == .scanning) {
                    state.phase.set(Phase.poweredOn); effects.stopScanning()
                }
                // CHANGE: the answer to a link request. Radio on: open it. Radio off: refuse.
                Do(Action.linkRequested, when: state.phase == .poweredOn || state.phase == .scanning) {
                    effects.openConnection()
                }
                Do(Action.linkRequested, when: state.phase != .poweredOn && state.phase != .scanning) {
                    effects.connectionsLost()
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
        public struct State { public var phase: Phase = Phase.disconnected }
        public enum Action: String, CaseIterable, Sendable {
            case connect, connected, beginDiscovery, finishDiscovery, discoveryFailed, cancelConnection, disconnect
        }

        public static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeviceEffects.self) { state, effects in
                Do(Action.connect, when: state.phase == .disconnected) {
                    state.phase.set(Phase.connecting); effects.requestLink()   // CHANGE: asks the central.
                }
                Do(Action.connected, when: state.phase == .connecting) { state.phase.set(Phase.connected) }
                Do(Action.beginDiscovery, when: state.phase == .connected) {
                    state.phase.set(Phase.discovering); effects.discoverServices()
                }
                Do(Action.finishDiscovery, when: state.phase == .discovering) { state.phase.set(Phase.ready) }
                Do(Action.discoveryFailed, when: state.phase == .discovering) { state.phase.set(Phase.connected) }
                Do(Action.cancelConnection, when: state.phase != .disconnected && state.phase != .disconnecting) {
                    state.phase.set(Phase.disconnecting); effects.closeConnection()
                }
                Do(Action.disconnect, when: state.phase != .disconnected) { state.phase.set(Phase.disconnected) }
                Reachable("canBrowseServices") { state.phase == .ready }
            }
        }
    }

    public static var spec: TLASpec {
        #spec(running: Central.self, Device.self) { central, device, link in
            // Device to central: the request.
            Deliver(device.effects.requestLink, to: central, as: .linkRequested)
            // Central to device: the answer "no", and the news "the radio is gone".
            // A device that is already disconnected drops it. That choice is now written and checked.
            Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)

            let radioOn = central.state.phase == .poweredOn || central.state.phase == .scanning

            Always("LiveDeviceNeedsRadio") {
                !link.isQuiet || device.state.phase == .disconnected || radioOn
            }
            // "Every refused request is answered." Needs fair delivery (owner question 3).
            LeadsTo("RefusalArrives",
                device.state.phase == .connecting && !radioOn,
                device.state.phase == .disconnected || radioOn)
            Reachable("canBrowseWhileScanning") {
                device.state.phase == .ready && central.state.phase == .scanning
            }
        }
    }
}
```

## The app side

```swift
let session = try BluetoothLink.Machine.makeMachine().connect { send in
    BluetoothDrivers(manager: manager, peripheral: peripheral)   // unwired effects only
}
try session.send(.central(.poweredOn))
try session.send(.device(.connect))   // the session delivers requestLink before send returns
```

The app writes no code that passes a message from one machine to the other.

## Two real findings I expect before any seed

I found these by reading. I did not run a check.

1. **Connect with the radio off.** In today's `PeripheralModel`, `connect` needs only `phase == .disconnected`.
   Nothing ties it to the central. A device can go to `connecting` while the central is `poweredOff`, and stay there.
   The app hides this: `Bluetooth` removes its devices when the radio goes off. A caller that keeps a `Device` can still do it.
   The sketch fixes it: the device asks, and the central answers.
2. **A disconnect that the device cannot accept.** `disconnect` needs `phase != .disconnected`.
   When the radio goes off, the central tells every device, also one that is already disconnected.
   Today `Device.didDisconnect` hides this with `if isEnabled(.disconnect)`. In the pair, the author must write `unaccepted: .discard`, or the check reports it.

## Why I believe the unseeded sketch passes `LiveDeviceNeedsRadio`

By hand, not by a run. The device leaves `disconnected` only through `connect`, which queues `requestLink`.
While that message waits, the link is not quiet. When it arrives and the radio is off, the central queues `connectionsLost`.
Each step that turns the radio off also queues `connectionsLost`. The link is quiet again only after the device took `disconnect` or was already disconnected.
One race stays legal and is worth a look: an old `connectionsLost` can end a new connection attempt after the radio is on again.
The rule above does not forbid that. A second rule could.
