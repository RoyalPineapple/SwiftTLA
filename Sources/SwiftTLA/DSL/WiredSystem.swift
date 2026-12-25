// The machinery of a model with members: a `@TLAModel` struct whose stored properties marked `@Owned` or `@Linked`
// are other models, each member's outputs taken by an `@Outputs(of:)` method.
//
// The members are ordinary models, declared anywhere. `@TLAModel` reads the model's own source only; Swift checks
// the rest through the members' generated types. The generated `Interleaving` is a `SystemMachine`, which runs the
// members' own generated machines. A model with members is itself a member of other models, to any depth: its
// actions are its own actions, its outputs its own outputs.
//
// A model's claims read the messages in flight to and from its `@Linked` members, `pendingDeliveries`, and whether it
// is idle, `isIdle`, which `@TLAModel` writes into the struct: the first private, so that only the model's claims
// read it.

/// An effect family that a wire can name: `@Outputs` gives each family a static member for each of its effects.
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

/// The formal names of a model with members, as its checker reports them and its TLA+ names them.
package enum SystemFormalNames {
    /// The built-in claim that every queue holds at most its capacity.
    package static let overfillCheckName = "NoQueueOverfill"
    /// The built-in claim that every receiver takes the message at the front of its queue: a refused message would
    /// wait for good and hold back every message behind it.
    package static let unacceptedCheckName = "NoUnacceptedMessage"
    /// The built-in claim that no queue waits for good: no front waits for room in a queue that itself waits for good.
    package static let stuckCheckName = "NoStuckMailbox"

    /// A member's state field under the member's role: `phone` + `state` is `phoneState`.
    package static func variableName(role: String, field: String) -> String {
        role + field.prefix(1).uppercased() + String(field.dropFirst())
    }

    /// A member's step or claim under the member's role: `phone_tapPair`.
    package static func stepName(role: String, label: String) -> String {
        role + "_" + label
    }

    /// The step that delivers the front message of a queue: `deliver_chime_outputs`.
    package static func deliveryStepName(from sender: String, effect: String) -> String {
        "deliver_" + sender + "_" + effect
    }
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
    let text = _reportValue(action)
    guard let open = text.firstIndex(of: "(") else { return name }
    return name + text[open...]
}

/// The value at `index` of an output's recorded values, typed as the receiving handler takes it.
@_documentation(visibility: internal)
public func _systemDeliveryValue<Value>(_ arguments: [OutputField], _ index: Int) throws -> Value {
    guard arguments.indices.contains(index) else { throw TransitionEffectError.invalidRequest }
    guard let typed = arguments[index].value as? Value else { throw TransitionEffectError.invalidRequest }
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
    let decode: @Sendable ([OutputField]) throws -> Value
    let equal: @Sendable (Value, Value) -> Bool

    /// The case `wrap` of the output whose values are `arguments`.
    public func output<Output>(_ arguments: [OutputField], _ wrap: (Value) -> Output) throws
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
    request.baseName
}
