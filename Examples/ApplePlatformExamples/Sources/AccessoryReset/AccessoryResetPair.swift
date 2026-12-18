import AccessoryPolicy
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, names: named(init))
macro AccessoryModel() = #externalMacro(module: "AccessoryModelPlugin", type: "AccessoryModelPlugin.ModelMacro")

@Effects
enum ResetHubEffect: Sendable {
    case linkLost
}

@Effects
enum ResetAccessoryEffect: Sendable {
    case requestLink
}

/// A model of a hub reset and the notification that clears its accessory's connection.
@AccessoryModel
struct AccessoryResetPair {
    @TLAModel(effects: ResetHubEffect.self)
    struct Hub {
        fileprivate(set) var powered = false
        fileprivate(set) var sendsResetNotice = false

        @Action mutating func installResetNotice() throws {
            try require(!powered && !sendsResetNotice)
            sendsResetNotice = true
            // A reset may already have left the accessory connected while the hub was off.
            effects.linkLost()
        }

        @Action mutating func powerOn() throws {
            try require(!powered)
            powered = true
        }

        @Action mutating func reset() throws {
            try require(powered)
            powered = false
            if sendsResetNotice { effects.linkLost() }
        }

        @Action mutating func linkRequested() throws {
            try require(powered)
            powered = true
        }
    }

    @TLAModel(effects: ResetAccessoryEffect.self)
    struct Accessory {
        fileprivate(set) var connected = false

        @Action mutating func connect() throws {
            try require(!connected)
            connected = true
            effects.requestLink()
        }

        @Action mutating func disconnect() throws {
            try require(connected)
            connected = false
        }
    }

    @PairBuilder
    static func pair(hub: MachineInPair<Hub>, accessory: MachineInPair<Accessory>, link: PairLink) -> [any PairComponent] {
        Deliver(accessory.effects.requestLink, to: hub, as: .linkRequested)
        Deliver(hub.effects.linkLost, to: accessory, as: .disconnect, unaccepted: .discard)
        Always("AccessoryNeedsPower") { !link.isQuiet || ResetPolicy.accepts(accessory.state.connected, hub.state.powered) }
        Always("InstalledNoticeKeepsAccessorySafe") {
            !hub.state.sendsResetNotice || !link.isQuiet || ResetPolicy.accepts(accessory.state.connected, hub.state.powered)
        }
        Reachable("ResetNoticeInstalled") { hub.state.sendsResetNotice }
    }
}
