import AccessoryPolicy
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
macro AccessoryModel() = #externalMacro(module: "AccessoryModelPlugin", type: "AccessoryModelPlugin.ModelMacro")

@TLAEffects
enum ResetHubEffect: Sendable {
    case linkLost
}

@TLAEffects
enum ResetAccessoryEffect: Sendable {
    case requestLink
}

/// A model of a hub reset and the notification that clears its accessory's connection.
@AccessoryModel
enum AccessoryResetPair {
    @TLAModel
    enum Hub {
        struct State {
            var powered: Bool = false
            var sendsResetNotice: Bool = false
        }

        enum Action: String, CaseIterable, Sendable {
            case installResetNotice, powerOn, reset, linkRequested
        }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: ResetHubEffect.self) { state, effects in
                Do(Action.installResetNotice, when: !state.powered && !state.sendsResetNotice) {
                    state.sendsResetNotice.set(true)
                    // A reset may already have left the accessory connected while the hub was off.
                    effects.linkLost()
                }
                Do(Action.powerOn, when: !state.powered) { state.powered.set(true) }
                Do(Action.reset, when: state.powered) {
                    state.powered.set(false)
                    If(state.sendsResetNotice) { effects.linkLost() }
                }
                Do(Action.linkRequested, when: state.powered) { state.powered.set(true) }
            }
        }
    }

    @TLAModel
    enum Accessory {
        struct State {
            var connected: Bool = false
        }

        enum Action: String, CaseIterable, Sendable {
            case connect, disconnect
        }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: ResetAccessoryEffect.self) { state, effects in
                Do(Action.connect, when: !state.connected) {
                    state.connected.set(true)
                    effects.requestLink()
                }
                Do(Action.disconnect, when: state.connected) { state.connected.set(false) }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Hub.self, Accessory.self) { hub, accessory, link in
            Deliver(accessory.effects.requestLink, to: hub, as: .linkRequested)
            Deliver(hub.effects.linkLost, to: accessory, as: .disconnect, unaccepted: .discard)
            Always("AccessoryNeedsPower") { !link.isQuiet || ResetPolicy.accepts(accessory.state.connected, hub.state.powered) }
            Always("InstalledNoticeKeepsAccessorySafe") {
                !hub.state.sendsResetNotice || !link.isQuiet || ResetPolicy.accepts(accessory.state.connected, hub.state.powered)
            }
            Reachable("ResetNoticeInstalled") { hub.state.sendsResetNotice }
        }
    }
}
