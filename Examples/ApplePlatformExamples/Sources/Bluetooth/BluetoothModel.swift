import SwiftTLA
import SwiftTLAMacros

@TLAEffects
@MainActor
public protocol ScanEffects: Sendable {
    func startScanning()
    func stopScanning()
}

@TLAModel
public struct BluetoothModel {
    public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn, scanning

        public static var defaultValue: Self { .unknown }
        public static let finiteValues = allCases
    }

    private enum Step: String, CaseIterable {
        case unknown, poweredOn, poweredOff, resetting, unsupported, unauthorized, startScan, stopScan
    }

    public static var spec: TLASpec {
        #spec(effects: ScanEffectsRequests.self) { scope, effects in
            let phase = scope.sharedVar(initial: Phase.unknown)

            Do(Step.unknown, when: phase != .unknown) {
                phase.set(Phase.unknown)
            }
            Do(Step.poweredOn, when: phase != .poweredOn && phase != .scanning) {
                phase.set(Phase.poweredOn)
            }
            Do(Step.poweredOff, when: phase != .poweredOff) {
                phase.set(Phase.poweredOff)
            }
            Do(Step.resetting, when: phase != .resetting) {
                phase.set(Phase.resetting)
            }
            Do(Step.unsupported, when: phase != .unsupported) {
                phase.set(Phase.unsupported)
            }
            Do(Step.unauthorized, when: phase != .unauthorized) {
                phase.set(Phase.unauthorized)
            }
            Do(Step.startScan, when: phase == .poweredOn) {
                phase.set(Phase.scanning)
                effects.startScanning()
            }
            Do(Step.stopScan, when: phase == .scanning) {
                phase.set(Phase.poweredOn)
                effects.stopScanning()
            }

            Reachable("canScan") { phase == .scanning }
        }
    }
}
