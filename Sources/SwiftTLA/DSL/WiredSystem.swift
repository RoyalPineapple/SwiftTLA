// The authoring words of a system: a `@TLAModel` struct whose stored properties are other models, and its wires.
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
//         }
//
//         @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }
//     }
//
// The members are ordinary models, declared anywhere. `@TLAModel` reads the system's own source only: the roles, the
// wires and the claims. Swift checks each wire's types: the key paths name members, the effect is one of the sender's
// effects, the action one of the receiver's actions, and both members are models a system can run
// (`SystemMemberMachine`). The values are never read. The generated `Interleaving` is a `SystemMachine`, which runs
// the members' own generated machines.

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
}

/// A wire of a system: an effect of one member arrives as an action of a member.
///
/// The messages of a wire wait in a queue of their own, first in, first out. Delivering one is a step of the system.
/// A message waits while the receiver refuses the action, unless the wire says `unaccepted: .discard`.
/// Every wire is weakly fair: a message that the receiver can take is delivered.
public struct Wire<System>: Sendable {
    /// A wire to an action without arguments: `Wire(\.phone, .pairRequest, to: \.device, .pairRequested)`.
    public init<Sender: ModelDefinition, Receiver: ModelDefinition>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to receiver: KeyPath<System, Receiver>, _ action: Receiver.Action,
        unaccepted: UnacceptedDelivery = .wait
    ) where Sender.Machine: SystemMemberMachine, Receiver.Machine: SystemMemberMachine {}

    /// A wire whose effect carries values to an action with the same arguments in the same order:
    /// `Wire(\.meter, .reading, to: \.log, Log.Action.Delivery.record)`.
    public init<Sender: ModelDefinition, Receiver: ModelDefinition, each Value>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to receiver: KeyPath<System, Receiver>, _ action: DeliveryAction<Receiver.Action, repeat each Value>,
        unaccepted: UnacceptedDelivery = .wait
    ) where Sender.Machine: SystemMemberMachine, Receiver.Machine: SystemMemberMachine {}
}

/// The wires of a system, the value of its `@Wiring` property.
public struct Wires<System>: Sendable {
    fileprivate init() {}
}

/// Collects the `Wire` statements of a `@Wiring` property. `@TLAModel` puts it on the property.
@resultBuilder
public enum WiringBuilder<System> {
    public static func buildExpression(_ wire: Wire<System>) -> [Wire<System>] { [wire] }
    public static func buildBlock(_ wires: [Wire<System>]...) -> [Wire<System>] { wires.flatMap { $0 } }
    public static func buildFinalResult(_: [Wire<System>]) -> Wires<System> { Wires() }
}
