import AccessoryPolicy
import SwiftTLA
import SwiftTLAMacros

// The model macro of this module's plugin, which links `ResetPolicy`. It names the conformances `@TLAModel` names: a
// model with members gets them from it.
// Workaround: the member macros (@Outputs, @Invariant, @Reachable) recognise a model only by the attribute names
// `TLAModel` and `PortModel` (`ModelSourceCompiler.modelAttribute`), so the plugin's macro must take one of them
// until that check accepts a plugin's own model macro.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine, _HeldMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
macro PortModel() = #externalMacro(module: "AccessoryModelPlugin", type: "AccessoryModelPlugin.ModelMacro")

/// A hub and an accessory, checked together: one model that holds both as members.
///
/// A hub reset can leave the accessory connected to a hub that has no power. The fix is the reset notice: once it is
/// installed, every reset tells the accessory that its link is lost.
@PortModel
struct AccessoryResetPair {
    @TLAModel
    struct Hub {
        @Outputs
        enum Output: Sendable {
            case linkLost
        }

        fileprivate(set) var powered = false
        fileprivate(set) var sendsResetNotice = false
        /// A link request that arrived while the hub was off. Powering on answers it.
        fileprivate(set) var linkWaiting = false

        @Action mutating func installResetNotice() throws {
            try #when(!powered && !sendsResetNotice, "Install the reset notice while the hub is off, once")
            sendsResetNotice = true
            // A reset may already have left the accessory connected while the hub was off. The notice also ends a
            // request that is still waiting.
            linkWaiting = false
            outputs.linkLost()
        }

        @Action mutating func powerOn() throws {
            try #when(!powered, "The hub is already on")
            powered = true
            linkWaiting = false
        }

        @Action mutating func reset() throws {
            try #when(powered, "The hub is off")
            powered = false
            if sendsResetNotice { outputs.linkLost() }
        }

        /// A hub without power keeps the request until it powers on.
        @Action mutating func linkRequested() {
            if !powered { linkWaiting = true }
        }
    }

    @TLAModel
    struct Accessory {
        @Outputs
        enum Output: Sendable {
            case requestLink
        }

        fileprivate(set) var connected = false

        @Action mutating func connect() throws {
            try #when(!connected, "The accessory is already connected")
            connected = true
            outputs.requestLink()
        }

        /// The hub's notice. It is accepted in every state: an accessory that is already disconnected has nothing to do.
        @Action mutating func linkLost() {
            if connected { connected = false }
        }
    }

    @Owned private(set) var hub = Hub()
    @Owned private(set) var accessory = Accessory()

    @Action mutating func installResetNotice() throws {
        try hub.installResetNotice()
    }

    @Action mutating func powerOn() throws {
        try hub.powerOn()
    }

    @Action mutating func reset() throws {
        try hub.reset()
    }

    @Action mutating func connect() throws {
        try accessory.connect()
    }

    /// The accessory's request reaches the hub inside the connect. A hub without power keeps it waiting.
    @Outputs(of: \Self.accessory)
    private mutating func accessorySaid(_ output: Accessory.Output) {
        switch output {
        case .requestLink: hub.linkRequested()
        }
    }

    /// A notice is always taken, inside the hub's step.
    @Outputs(of: \Self.hub)
    private mutating func hubSaid(_ output: Hub.Output) {
        switch output {
        case .linkLost: accessory.linkLost()
        }
    }

    /// The shared rule, whenever no link request waits: a connected accessory needs a powered hub.
    @Invariant var accessoryNeedsPower: Bool {
        hub.linkWaiting || ResetPolicy.accepts(accessory.connected, hub.powered)
    }

    /// The same rule, once the reset notice is installed.
    @Invariant var installedNoticeKeepsAccessorySafe: Bool {
        !hub.sendsResetNotice || hub.linkWaiting || ResetPolicy.accepts(accessory.connected, hub.powered)
    }

    @Reachable var resetNoticeInstalled: Bool { hub.sendsResetNotice }
}
