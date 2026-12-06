import SwiftTLA
import SwiftTLAMacros

@TLAEffects
public enum ScanEffect: Sendable {
    case startScanning, stopScanning
}

@TLAModel
public enum BluetoothModel {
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
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: ScanEffect.self) { state, effects in
            Do(Action.unknown, when: state.phase != .unknown) {
                state.phase.set(Phase.unknown)
            }
            Do(Action.poweredOn, when: state.phase != .poweredOn && state.phase != .scanning) {
                state.phase.set(Phase.poweredOn)
            }
            Do(Action.poweredOff, when: state.phase != .poweredOff) {
                state.phase.set(Phase.poweredOff)
            }
            Do(Action.resetting, when: state.phase != .resetting) {
                state.phase.set(Phase.resetting)
            }
            Do(Action.unsupported, when: state.phase != .unsupported) {
                state.phase.set(Phase.unsupported)
            }
            Do(Action.unauthorized, when: state.phase != .unauthorized) {
                state.phase.set(Phase.unauthorized)
            }
            Do(Action.startScan, when: state.phase == .poweredOn) {
                state.phase.set(Phase.scanning)
                effects.startScanning()
            }
            Do(Action.stopScan, when: state.phase == .scanning) {
                state.phase.set(Phase.poweredOn)
                effects.stopScanning()
            }

            Reachable("canScan") { state.phase == .scanning }
        }
    }
}

public enum BluetoothChecks {
    public static let scanning = BluetoothModel.Machine.ValidationScenario.run(
        "scanning", checking: [.canScan]
    )
}
