import SwiftTLA
import SwiftTLAMacros

@TLAEffects
@MainActor
public protocol PeripheralEffects: Sendable {
    func openConnection()
    func closeConnection()
    func discoverServices()
}

@TLAModel
public struct PeripheralModel {
    public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case disconnected, connecting, connected, discovering, ready, disconnecting
        public static var defaultValue: Self { .disconnected }
        public static let finiteValues = allCases
    }
    private enum Step: String, CaseIterable {
        case connect, connected, beginDiscovery, finishDiscovery, discoveryFailed, cancelConnection, disconnect
    }

    public static var spec: TLASpec {
        #spec(effects: PeripheralEffectsRequests.self) { scope, effects in
            let phase = scope.sharedVar(initial: Phase.disconnected)

            Do(Step.connect, when: phase == .disconnected) {
                phase.set(Phase.connecting)
                effects.openConnection()
            }
            Do(Step.connected, when: phase == .connecting) {
                phase.set(Phase.connected)
            }
            Do(Step.beginDiscovery, when: phase == .connected) {
                phase.set(Phase.discovering)
                effects.discoverServices()
            }
            Do(Step.finishDiscovery, when: phase == .discovering) {
                phase.set(Phase.ready)
            }
            Do(Step.discoveryFailed, when: phase == .discovering) {
                phase.set(Phase.connected)
            }
            Do(Step.cancelConnection, when: phase != .disconnected && phase != .disconnecting) {
                phase.set(Phase.disconnecting)
                effects.closeConnection()
            }
            Do(Step.disconnect, when: phase != .disconnected) {
                phase.set(Phase.disconnected)
            }

            Reachable("canBrowseServices") { phase == .ready }
        }
    }
}
