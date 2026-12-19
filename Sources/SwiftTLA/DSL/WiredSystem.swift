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
//
// The same struct may have state, `@Action` methods and effects of its own next to its members: one more box, `self`.
// Its own actions are inputs and its own effects that no wire carries are outputs, under their own names. A `Wire`
// may end at an own action, `Wire(\.sensor, .lowBattery, to: .batteryWarning)`, or start at an own effect,
// `Wire(.alarm, to: \.siren, .ring)`.
//
// A wire's queue holds one message, or `capacity:` messages. A model's claims read the messages waiting on its own
// wires, `pendingDeliveries`, and whether it is idle, `isIdle`, which `@TLAModel` writes into the struct: the first
// private, so that only the model's claims read it.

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
/// A message waits while the receiver refuses the action: no message is lost.
/// Every wire is weakly fair: a message that the receiver can take is delivered.
///
/// The queue holds one message, or `capacity:` messages (a whole number of 1 or more): a step that would add a message
/// to a full queue is not a step. The model's `pendingDeliveries` names the messages waiting on a wire by the effect's
/// name, or by the name `as:` gives (a Swift identifier), which two wires of one model whose effects share a name need.
public struct Wire<System>: Sendable {
    /// A wire to an action without arguments: `Wire(\.phone, .pairRequest, to: \.device, .pairRequested)`.
    public init<Sender: SystemMemberModel, Receiver: SystemMemberModel>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to receiver: KeyPath<System, Receiver>, _ action: Receiver.Machine.Action,
        capacity: Int = 1, as name: String? = nil
    ) {}

    /// A wire whose effect carries values to an action with the same arguments in the same order:
    /// `Wire(\.meter, .reading, to: \.log, Log.Action.Delivery.record)`.
    public init<Sender: SystemMemberModel, Receiver: SystemMemberModel, each Value>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to receiver: KeyPath<System, Receiver>, _ action: DeliveryAction<Receiver.Machine.Action, repeat each Value>,
        capacity: Int = 1, as name: String? = nil
    ) {}
}

/// A generated receiver action and the ordered types of the values it takes. A wire whose effect carries values names
/// it through the receiver's generated `Action.Delivery` member: `Wire(\.meter, .reading, to: \.log, Log.Action.Delivery.record)`.
public struct DeliveryAction<Action: Hashable & Sendable, each Value>: Sendable {
    package let formalLabel: String

    /// Implementation entry point for generated delivery members. The generated declaration provides the case's
    /// label and constructor together. Calling this initializer directly does not establish that correspondence.
    @_documentation(visibility: internal)
    public init<Label: RawRepresentable>(_generated label: Label, declaring _: (repeat each Value) -> Action)
    where Label.RawValue == String {
        formalLabel = label.rawValue
    }
}

/// The formal names of a model with members, as its checker reports them and its TLA+ names them.
package enum SystemFormalNames {
    /// The built-in claim that every queue holds at most its wire's capacity.
    package static let overfillCheckName = "NoQueueOverfill"

    /// A member's state field under the member's role: `phone` + `state` is `phoneState`.
    package static func variableName(role: String, field: String) -> String {
        role + field.prefix(1).uppercased() + String(field.dropFirst())
    }

    /// A member's step or claim under the member's role: `phone_tapPair`.
    package static func stepName(role: String, label: String) -> String {
        role + "_" + label
    }

    /// The step that delivers the front message of a wire: `deliver_phone_pairRequest`.
    package static func deliveryStepName(from sender: String, effect: String) -> String {
        "deliver_" + sender + "_" + effect
    }

    /// Whether a value of the Swift type can travel on a wire: `Int`, `String` or `Bool`.
    package static func isDeliveryPayloadType(_ swiftType: String?) -> Bool {
        switch swiftType {
        case "Int", "Swift.Int", "String", "Swift.String", "Bool", "Swift.Bool": true
        default: false
        }
    }
}

/// The wires with an end at the model's own part: an effect of a member to an action of the model's own, and an effect of
/// the model's own to an action of a member. `Spec` is the model's generated specification, which names its own actions
/// and effects (`OwnAction`, `OwnEffect`): Swift finds it through the model's `Machine`.
extension Wire where System: SystemMemberModel {
    /// A wire to an own action without arguments: `Wire(\.device, .lowBattery, to: .batteryWarning)`.
    public init<Sender: SystemMemberModel, Spec>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect, to action: Spec.OwnAction,
        capacity: Int = 1, as name: String? = nil
    ) where System.Machine == SystemMachine<Spec> {}

    /// A wire whose effect carries values to an own action with the same arguments in the same order:
    /// `Wire(\.meter, .reading, to: Home.Action.Delivery.record)`.
    public init<Sender: SystemMemberModel, Spec, each Value>(
        _ sender: KeyPath<System, Sender>, _ effect: Sender.Machine.SystemEffects.Effect,
        to action: DeliveryAction<Spec.OwnAction, repeat each Value>,
        capacity: Int = 1, as name: String? = nil
    ) where System.Machine == SystemMachine<Spec> {}

    /// A wire from an own effect to an action of a member without arguments: `Wire(.alarm, to: \.phone, .ring)`.
    public init<Receiver: SystemMemberModel, Spec>(
        _ effect: Spec.OwnEffect, to receiver: KeyPath<System, Receiver>, _ action: Receiver.Machine.Action,
        capacity: Int = 1, as name: String? = nil
    ) where System.Machine == SystemMachine<Spec> {}

    /// A wire whose own effect carries values to an action of a member with the same arguments in the same order.
    public init<Receiver: SystemMemberModel, Spec, each Value>(
        _ effect: Spec.OwnEffect, to receiver: KeyPath<System, Receiver>,
        _ action: DeliveryAction<Receiver.Machine.Action, repeat each Value>,
        capacity: Int = 1, as name: String? = nil
    ) where System.Machine == SystemMachine<Spec> {}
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

    /// Passes the member's action with arguments through: `Passthrough(\.meter, .record)`. The system's action takes
    /// the same arguments: `.record(value: 2)`. Swift finds `.record` among the member's `SystemActions`, which name
    /// only its actions with arguments.
    public init<Member: SystemMemberModel>(_ member: KeyPath<System, Member>, _ action: Member.Machine.SystemActions,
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

/// What a model's member names for each of its actions, as `SystemMemberMachine.SystemActions` declares them, for a
/// model holding it: a member's action, without arguments, is a `SystemAction`; an action with arguments is a call that
/// takes them (`SystemActionCall`); any other name, such as an effect, is `SystemNoAction`. A wired model lifts the
/// entry of each `Passthrough` line into its own `Action`, so that the name works the same at every depth.
///
/// `@TLAModel` writes, for each passthrough, `Member.Machine.SystemActions().name._lifted(...)`, and Swift picks what it
/// is: the macro reads only the wired model's own syntax.
public struct SystemAction<Action: Sendable>: Sendable {
    /// The action of the model that holds the table.
    public let action: Action

    public init(_ action: Action) {
        self.action = action
    }

    /// The same action, as the case `wrap` of a model holding it.
    public func _lifted<Outer>(_ wrap: @escaping @Sendable (Action) -> Outer,
                               _: @escaping @Sendable (Outer) -> Action?) -> SystemAction<Outer> {
        SystemAction<Outer>(wrap(action))
    }

    /// What a wired model's `Action` declares for the name: the action itself.
    public var _value: Action { action }
}

/// An action with arguments, as a model's `SystemActions` names it: called with the arguments, it gives the action
/// of the model that holds the table. The member's macro writes one type of it for each such action, with the action's
/// own argument labels and types; `_lift` carries it to the `Action` of each model that passes it through.
public protocol SystemActionCall: Sendable {
    /// The action type of the model that declares the action.
    associatedtype Base
    /// The action type of the model that holds the table.
    associatedtype Result
    var _lift: SystemLift<Base, Result> { get }
}

extension SystemActionCall {
    /// What a wired model's `Action` declares for the name: the call itself, `.record(value: 2)`.
    public var _value: Self { self }
}

/// How an action of the model that declares it becomes an action of a model that holds it, any number of walls out,
/// and which actions of the holder are of that kind: `record(value:)` at every value.
public struct SystemLift<Base, Result>: Sendable {
    /// The holder's action for the declaring model's action.
    public let wrap: @Sendable (Base) -> Result
    /// Whether the holder's action is one of this kind.
    public let matches: @Sendable (Result) -> Bool

    /// The declaring model's own actions of one kind: those `matching` accepts.
    public init(matching: @escaping @Sendable (Base) -> Bool) where Base == Result {
        wrap = { $0 }
        matches = matching
    }

    private init(wrap: @escaping @Sendable (Base) -> Result, matches: @escaping @Sendable (Result) -> Bool) {
        self.wrap = wrap
        self.matches = matches
    }

    /// The same kind, one wall further out: `wrap` puts a holder's action in the outer model's, `unwrap` takes it out.
    public func lifted<Outer>(_ outer: @escaping @Sendable (Result) -> Outer,
                              _ unwrap: @escaping @Sendable (Outer) -> Result?) -> SystemLift<Base, Outer> {
        let wrap = self.wrap, matches = self.matches
        return SystemLift<Base, Outer>(wrap: { outer(wrap($0)) }, matches: { unwrap($0).map(matches) ?? false })
    }
}

/// A name that is no action of the model whose `SystemActions` is asked: an effect, as a wired model's `Passthrough`
/// line may name.
public struct SystemNoAction: Sendable {
    public init() {}

    /// No action, one wall further out.
    public func _lifted<Inner, Outer>(_: @escaping @Sendable (Inner) -> Outer,
                                      _: @escaping @Sendable (Outer) -> Inner?) -> SystemNoAction { self }

    /// What a wired model's `Action` declares for the name: no action, which the outside cannot send.
    public var _value: SystemEffectName { SystemEffectName() }
}

/// A passed-through effect, as the system's `Action` names it: an output of the system, which the outside cannot send.
public struct SystemEffectName: Hashable, Sendable {
    fileprivate init() {}
}

/// The name of a passthrough that is an action with arguments, as a wired model's `SystemActions` declares it: `.name`
/// in a `Passthrough` line of a model holding it. Only an action with arguments is a `SystemActions` value: a name
/// without arguments is the member's `Action`, and an effect its `Effect`.
@_documentation(visibility: internal)
public func _systemActionName<Table, Call: SystemActionCall>(_ table: Table, _: Call) -> Table {
    table
}

/// A passthrough of an action without arguments is named by the member's `Action`: no `SystemActions` value.
@_documentation(visibility: internal)
public func _systemActionName<Table, Action>(_: Table, _: SystemAction<Action>) -> SystemNoAction {
    SystemNoAction()
}

/// A passthrough of an effect is named by the member's `Effect`: no `SystemActions` value.
@_documentation(visibility: internal)
public func _systemActionName<Table>(_: Table, _: SystemNoAction) -> SystemNoAction {
    SystemNoAction()
}

/// What a `Passthrough` line names, as the generated effect family of a wired model declares it: the family's effect
/// `output` when the member's `SystemActions` has no action of the name. `@TLAModel` writes
/// `public static let name = _systemOutput(Effect(), Member.Machine.SystemActions().name)` for every passthrough, so
/// only a passed-through effect is an `Effect` of the wired model, which a model holding it can wire, pass through or
/// ignore.
@_documentation(visibility: internal)
public func _systemOutput<Effect>(_ output: Effect, _: SystemNoAction) -> Effect {
    output
}

/// What a `Passthrough` line names when it is a member's action: an action of the wired model, not one of its effects.
@_documentation(visibility: internal)
public func _systemOutput<Effect, Action>(_: Effect, _: SystemAction<Action>) -> SystemInputName {
    SystemInputName()
}

/// What a `Passthrough` line names when it is a member's action with arguments.
@_documentation(visibility: internal)
public func _systemOutput<Effect, Call: SystemActionCall>(_: Effect, _: Call) -> SystemInputName {
    SystemInputName()
}

/// A passed-through action, as the effect family of a wired model names it: an input, which no wire can carry, and
/// which a model holding it need not name in its wiring.
public struct SystemInputName: Hashable, Sendable, SystemOutputKind {
    public typealias _Unnamed = SystemNamed

    fileprivate init() {}
}

// The check that a model names every effect of its members (`_EveryEffect`). The family of a member declares a
// protocol with one associated type for each name, and a model holding it declares a type of that protocol with
// `typealias name = SwiftTLA.SystemNamed` for each name its wiring gives the member. A name the holder leaves out
// takes the protocol's default: `SystemNamed` for a passed-through action, which the holder need not name, and
// `SystemUnnamedEffect` for an effect, which is no `SystemNameMark`, so Swift reports the missing name. The family of
// a model of `@Action` steps lists only its effects, with no default.

/// A name that a model's wiring gives a member.
public protocol SystemNameMark {}

/// What a model holding a member declares for each name its wiring gives the member.
public enum SystemNamed: SystemNameMark {}

/// The default of a wired model's passed-through effect: not a `SystemNameMark`, so a model holding it must name it.
public enum SystemUnnamedEffect {}

/// What a passthrough of a wired model is, as its effect family declares it: an effect (the family's `Effect`) or an
/// action (`SystemInputName`). `_Unnamed` is the default of the name in `_EveryEffect`.
public protocol SystemOutputKind {
    associatedtype _Unnamed
}

/// Tells Swift what a passthrough of a wired model is, from the type of its `Effect` member: `@TLAModel` writes one
/// type of it for each passthrough, `static let value = Effect.name`, and the default of the name in `_EveryEffect` is
/// `Probe.Kind._Unnamed`.
public protocol _SystemOutputProbe {
    associatedtype Kind: SystemOutputKind
    static var value: Kind { get }
}

/// How the trace of a system shows a passed-through action: its public name with the member's arguments,
/// `record(value: 2)`.
@_documentation(visibility: internal)
public func _systemPassthroughDescription(_ name: String, _ action: some Sendable) -> String {
    let text = String(describing: action)
    guard let open = text.firstIndex(of: "(") else { return name }
    return name + text[open...]
}

/// The value at `index` of a message's values, as the receiving action takes it: one value of a case of a wired model's
/// `Delivery`. The receiver's generated `_DeliveryValues` writes one call for each value of an action with arguments.
@_documentation(visibility: internal)
public func _systemDeliveryValue<Value>(_ arguments: [TransitionEffectObservation.Argument], _ index: Int) throws -> Value {
    guard arguments.indices.contains(index) else { throw TransitionEffectError.invalidRequest }
    let value: Any = switch arguments[index] {
    case .integer(let integer): integer
    case .string(let string): string
    case .boolean(let boolean): boolean
    }
    guard let typed = value as? Value else { throw TransitionEffectError.invalidRequest }
    return typed
}

// The `Output` enum of a model with members. `@TLAModel` reads only the model's own syntax, so it cannot tell which
// `Passthrough` lines name effects, nor which values an effect carries. It writes one case for every line, named by
// its public name, whose value type Swift finds from the line's member: the member's `_Payload` gives an effect's
// values as a function type, and `SystemNoPayload` for an action. `_systemOutputPayload` turns the first into the
// tuple of its values and the second into `Never`, so a passed-through action is a case that has no value: a `switch`
// over the outputs leaves it out.

/// The values one case of a model's `Output` carries, and how to read and compare them.
public struct SystemOutputPayload<Value>: Sendable {
    let decode: @Sendable ([TransitionEffectObservation.Argument]) throws -> Value
    let equal: @Sendable (Value, Value) -> Bool

    /// The case `wrap` of the output whose values are `arguments`.
    public func output<Output>(_ arguments: [TransitionEffectObservation.Argument], _ wrap: (Value) -> Output) throws
        -> Output {
        wrap(try decode(arguments))
    }

    /// Whether two values of the case are equal.
    public func isEqual(_ left: Value, _ right: Value) -> Bool {
        equal(left, right)
    }
}

/// The payload of an effect that carries `Value`s, in order: one value is itself, none is `()`, more are a tuple.
@_documentation(visibility: internal)
public func _systemOutputPayload<each Value: Equatable & Sendable>(_: (repeat each Value) -> Void)
    -> SystemOutputPayload<(repeat each Value)> {
    SystemOutputPayload(decode: { arguments in
        var index = 0
        func next<Element>(_: Element.Type) throws -> Element {
            defer { index += 1 }
            return try _systemDeliveryValue(arguments, index)
        }
        let values = (repeat try next((each Value).self))
        guard index == arguments.count else { throw TransitionEffectError.invalidRequest }
        return values
    }, equal: { left, right in
        for (one, other) in repeat (each left, each right) {
            guard one == other else { return false }
        }
        return true
    })
}

/// The payload of a passthrough that is an action: no value at all.
@_documentation(visibility: internal)
public func _systemOutputPayload(_: SystemNoPayload) -> SystemOutputPayload<Never> {
    SystemOutputPayload(decode: { _ in throw TransitionEffectError.invalidRequest }, equal: _systemNoValuesAreEqual)
}

/// Two values of a type that has none.
@Sendable private func _systemNoValuesAreEqual<Value>(_: Value, _: Value) -> Bool {
    false
}

/// Tells Swift the value type of one case of a model's `Output`: `@TLAModel` writes one type of it for each line,
/// `static let payload = _systemOutputPayload(Member.Machine.SystemEffects._Payload().name)`.
public protocol _SystemOutputPayloadProbe {
    associatedtype Value
    static var payload: SystemOutputPayload<Value> { get }
}

/// The name of a request without its argument labels, as a case of a model's `Output` is named.
@_documentation(visibility: internal)
public func _systemOutputName(_ request: TransitionEffectObservation) -> String {
    String(request.signature.prefix { $0 != "(" })
}
