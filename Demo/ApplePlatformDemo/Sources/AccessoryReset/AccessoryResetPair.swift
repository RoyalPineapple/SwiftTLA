import AccessoryPolicy
import SwiftTLA
import SwiftTLAMacros

// The model macro of this module's plugin, which links `ResetPolicy`. It names `SystemMemberModel` as `@TLAModel` does:
// a model with members gets its conformances from it.
// Workaround: the member macros (@Wiring, @Invariant, @Reachable) recognise a model only by the attribute names
// `TLAModel` and `PortModel` (`ModelSourceCompiler.modelAttribute`), so the plugin's macro must take one of them
// until that check accepts a plugin's own model macro.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, names: named(init))
macro PortModel() = #externalMacro(module: "AccessoryModelPlugin", type: "AccessoryModelPlugin.ModelMacro")

@Effects
enum ResetHubEffect: Sendable {
    case linkLost
}

@Effects
enum ResetAccessoryEffect: Sendable {
    case requestLink
}

/// A hub and an accessory, checked together: one model that holds both as members.
///
/// A hub reset can leave the accessory connected to a hub that has no power. The fix is the reset notice: once it is
/// installed, every reset tells the accessory that its link is lost.
@PortModel
struct AccessoryResetPair {
    @TLAModel(effects: ResetHubEffect.self)
    struct Hub {
        fileprivate(set) var powered = false
        fileprivate(set) var sendsResetNotice = false

        @Action mutating func installResetNotice() throws {
            try #when(!powered && !sendsResetNotice)
            sendsResetNotice = true
            // A reset may already have left the accessory connected while the hub was off.
            effects.linkLost()
        }

        @Action mutating func powerOn() throws {
            try #when(!powered)
            powered = true
        }

        @Action mutating func reset() throws {
            try #when(powered)
            powered = false
            if sendsResetNotice { effects.linkLost() }
        }

        @Action mutating func linkRequested() throws {
            try #when(powered)
            powered = true
        }
    }

    @TLAModel(effects: ResetAccessoryEffect.self)
    struct Accessory {
        fileprivate(set) var connected = false

        @Action mutating func connect() throws {
            try #when(!connected)
            connected = true
            effects.requestLink()
        }

        /// The hub's notice. It is accepted in every state: an accessory that is already disconnected has nothing to do.
        @Action mutating func linkLost() {
            if connected { connected = false }
        }
    }

    @Owned private(set) var hub = Hub()
    @Owned private(set) var accessory = Accessory()

    // A request waits until the hub is powered. A notice is always taken.
    @Wiring var wires: Wires<Self> {
        Wire(\.accessory, .requestLink, to: \.hub, .linkRequested)
        Wire(\.hub, .linkLost, to: \.accessory, .linkLost)
        Passthrough(\.hub, .installResetNotice)
        Passthrough(\.hub, .powerOn)
        Passthrough(\.hub, .reset)
        Passthrough(\.accessory, .connect)
    }

    /// The shared rule, once no message waits: a connected accessory needs a powered hub.
    @Invariant var accessoryNeedsPower: Bool {
        !isIdle || ResetPolicy.accepts(accessory.connected, hub.powered)
    }

    /// The same rule, once the reset notice is installed.
    @Invariant var installedNoticeKeepsAccessorySafe: Bool {
        !hub.sendsResetNotice || !isIdle || ResetPolicy.accepts(accessory.connected, hub.powered)
    }

    @Reachable var resetNoticeInstalled: Bool { hub.sendsResetNotice }
}
