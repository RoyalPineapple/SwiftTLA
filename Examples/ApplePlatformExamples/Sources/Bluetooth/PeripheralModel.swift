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
public enum PeripheralModel {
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
        #spec(State.self, actions: Action.self, effects: PeripheralEffects.self) { state, effects in
            Do(Action.connect, when: state.phase == .disconnected) {
                state.phase.set(Phase.connecting)
                effects.openConnection()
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

public enum PeripheralChecks {
    public static let serviceDiscovery = PeripheralModel.Machine.ValidationScenario.run(
        "serviceDiscovery", checking: [.canBrowseServices]
    )
}
