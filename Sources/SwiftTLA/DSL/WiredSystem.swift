// The authoring words of a system: a `@TLAModel` struct whose stored properties are other models, and its wiring.
//
//     @TLAModel(effects: PhoneOut.self) struct Phone { ... }
//     @TLAModel(effects: DeviceOut.self) struct Device { ... }
//
//     @TLAModel
//     struct Pairing {
//         private(set) var phone = Phone()
//         private(set) var device = Device()
//
//         @Wiring var wires: Wires<Self> {
//             Wire(\.phone, .pairRequest, to: \.device, .pairRequested)
//             Wire(\.device, .accepted, to: \.phone, .paired)
//             Passthrough(\.phone, .tapPair)
//             Ignored(\.device, .log)
//         }
//
//         @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }
//     }
//
// A wiring has three words. `Wire` queues an effect of one member for an action of a member: the receiving action owns
// the wait. `Passthrough` makes a member's action an action of the system, or a member's effect an effect of the
// system, under the same name or the one `as:` gives; a passthrough never waits. `Ignored` drops effects on purpose.
// Every effect of every member is named exactly once; a member's action that no `Passthrough` names is not an input.
//
// The members are ordinary models, declared anywhere. `@TLAModel` reads the system's own source only. Swift checks
// each line's types: the key paths name members, an effect is one of the member's effects, an action one of its
// actions, and every member is a model a system can run (`SystemMemberModel`). The values are never read. The
// generated `Interleaving` is a `SystemMachine`, which runs the members' own generated machines.
//
// A wired model is itself a member of other models, to any depth: its actions are its passed-through actions, its
// effects its passed-through effects, and the deliveries on its wires are steps it takes with no outside input.

/// An effect family that a wire can name: `@Effects` gives each family a static member for each of its effects.
public protocol WiredEffects {
    /// The effects of the family, one static member each: `.pairRequest`.
    associatedtype Effect: Sendable
}

/// The effect family of a model without effects: a wire cannot name an effect of it.
public enum NoWiredEffects: WiredEffects {
    public struct Effect: Sendable {
        private init() {}
    }

    /// Every effect of the family, one requirement each, for the check that a system names each one: none.
    public protocol _EveryEffect {}

    /// The values each effect carries: none. A name that is not an effect has no payload.
    @dynamicMemberLookup
    public struct _Payload {
        public init() {}
        public subscript(dynamicMember _: String) -> SystemNoPayload { SystemNoPayload() }
    }
}

/// What an effect family's `_Payload` gives for a name that is no effect of the family: a passed-through action of a
/// wired model, which its own effect family names too. A wire cannot carry it.
public struct SystemNoPayload: Sendable {
    public init() {}
}

/// A wire of a system: an effect of one member arrives as an action of a member.
///
/// The messages of a wire wait in a queue of their own, first in, first out. Delivering one is a step of the system.
/// A message waits while the receiver refuses the action, unless the wire says `unaccepted: .discard`.
/// Every wire is weakly fair: a message that the receiver can take is delivered.
public struct Wire<System>: Sendable {
    /// A wire to an action without arguments: `Wire(\.phone, .pairRequest, to: \.device, .pairRequested)`.
    public init<Sender: SystemMemberModel, Receiver: SystemMemberModel>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to receiver: KeyPath<System, Receiver>, _ action: Receiver.Machine.Action,
        unaccepted: UnacceptedDelivery = .wait
    ) {}

    /// A wire whose effect carries values to an action with the same arguments in the same order:
    /// `Wire(\.meter, .reading, to: \.log, Log.Action.Delivery.record)`.
    public init<Sender: SystemMemberModel, Receiver: SystemMemberModel, each Value>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to receiver: KeyPath<System, Receiver>, _ action: DeliveryAction<Receiver.Machine.Action, repeat each Value>,
        unaccepted: UnacceptedDelivery = .wait
    ) {}
}

/// A passthrough of a system: an action of a member becomes an action of the system, or an effect of a member an
/// effect of the system, with the same values. The name is the member's, or the one `as:` gives.
///
/// A passed-through action is an outside input of the system. A passed-through effect leaves the system in the same
/// step. Neither waits in a queue.
public struct Passthrough<System>: Sendable {
    /// Passes the member's action through: `Passthrough(\.phone, .tapPair)` or `Passthrough(\.phone, .tapPair, as: "pair")`.
    public init<Member: SystemMemberModel>(_ member: KeyPath<System, Member>, _ action: Member.Machine.Action,
                                           as name: String? = nil) {}

    /// Passes the member's effect through: `Passthrough(\.device, .accepted)` or with `as: "paired"`.
    public init<Member: SystemMemberModel>(_ member: KeyPath<System, Member>, _ effect: Member.Machine.SystemEffects.Effect,
                                           as name: String? = nil) {}
}

/// Effects of a member that the system drops on purpose: `Ignored(\.device, .log, .trace)`.
public struct Ignored<System>: Sendable {
    public init<Member: SystemMemberModel>(_ member: KeyPath<System, Member>,
                                           _ effects: Member.Machine.SystemEffects.Effect...) {}
}

/// The wiring of a system, the value of its `@Wiring` property.
public struct Wires<System>: Sendable {
    fileprivate init() {}
}

/// Collects the `Wire`, `Passthrough` and `Ignored` lines of a `@Wiring` property. `@TLAModel` puts it on the property.
@resultBuilder
public enum WiringBuilder<System> {
    public static func buildExpression(_: Wire<System>) -> Wires<System> { Wires() }
    public static func buildExpression(_: Passthrough<System>) -> Wires<System> { Wires() }
    public static func buildExpression(_: Ignored<System>) -> Wires<System> { Wires() }
    public static func buildBlock(_: Wires<System>...) -> Wires<System> { Wires() }
}

/// What a `Passthrough` line names, as the generated `Action` of a system declares it: the system's action `input`
/// for a member's action. `@TLAModel` writes `public static let name = _systemInput(...)` for every passthrough, and
/// Swift picks this overload or the one for an effect, so only a passed-through action is an `Action`.
@_documentation(visibility: internal)
public func _systemInput<Action: Hashable & Sendable, Member: SystemMemberModel>(
    _ input: Action, _: Member.Type, _: Member.Machine.Action
) -> Action {
    input
}

/// What a `Passthrough` line names when it is a member's effect: an effect of the system, not one of its actions.
@_documentation(visibility: internal)
public func _systemInput<Action: Hashable & Sendable, Member: SystemMemberModel>(
    _: Action, _: Member.Type, _: Member.Machine.SystemEffects.Effect
) -> SystemEffectName {
    SystemEffectName()
}

/// A passed-through effect, as the system's `Action` names it: an output of the system, which the outside cannot send.
public struct SystemEffectName: Hashable, Sendable {
    fileprivate init() {}
}

/// What a `Passthrough` line names, as the generated effect family of a wired model declares it: the family's effect
/// `output` for a member's effect. `@TLAModel` writes `public static let name = _systemOutput(Effect(), ...)` for every
/// passthrough, and Swift picks this overload or the one for an action, so only a passed-through effect is an `Effect`
/// of the wired model, which a model holding it can wire, pass through or ignore.
@_documentation(visibility: internal)
public func _systemOutput<Effect: Sendable, Member: SystemMemberModel>(
    _ output: Effect, _: Member.Type, _: Member.Machine.SystemEffects.Effect
) -> Effect {
    output
}

/// What a `Passthrough` line names when it is a member's action: an action of the wired model, not one of its effects.
@_documentation(visibility: internal)
public func _systemOutput<Effect: Sendable, Member: SystemMemberModel>(
    _: Effect, _: Member.Type, _: Member.Machine.Action
) -> SystemInputName {
    SystemInputName()
}

/// A passed-through action, as the effect family of a wired model names it: an input, which no wire can carry.
public struct SystemInputName: Hashable, Sendable {
    fileprivate init() {}
}
