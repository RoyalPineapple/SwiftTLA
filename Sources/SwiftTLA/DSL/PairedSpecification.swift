/// A typed reference to a paired machine in the pair's `@PairBuilder` body.
///
/// `state` reads the machine's state fields in a rule of the pair. `effects` names an effect in a wire.
/// See Documentation/Proposals/CheckingMachinesTogether.md.
public struct MachineInPair<Model: ModelDefinition>: Sendable {
    /// Reads a state field of this machine by its Swift name.
    @dynamicMemberLookup
    public struct StateFields: Sendable {
        fileprivate let role: String

        public subscript<Value: TLAValueType>(dynamicMember field: KeyPath<Model.State, Value>) -> Expr<Value> {
            guard let identity = Model.State.fieldIdentities[field] else {
                return Expr(.sourceIssue(.recordField(type: String(reflecting: Model.State.self))))
            }
            return Expr(.variable(PairedMachines.variableName(role: role, field: identity.sourceName)))
        }
    }

    fileprivate let role: String
    fileprivate let sender: PairedMachines.Sender

    public var state: StateFields { .init(role: role) }
}

extension MachineInPair where Model.State: _AuthoredModelState, Model.State.Effects: TransitionEffects {
    /// The machine's effects, to name one in `Deliver`.
    public var effects: Model.State.Effects { .init() }
}

/// The two queues between the machines of a pair.
public struct PairLink: Sendable {
    fileprivate let roles: (first: String, second: String)

    /// True when no message waits in either direction.
    public var isQuiet: Expr<Bool> { Expr(PairedMachines.isQuiet(first: roles.first, second: roles.second)) }
}

/// What happens to a message at the front of a queue that the receiver cannot accept.
public enum UnacceptedDelivery: Sendable {
    /// The built-in check `NoUnacceptedMessage` reports it. This is the default of a pair.
    case fail
    /// The message leaves the queue and the receiver does not change.
    case discard
    /// The message waits until the receiver accepts it. This is the default of a wire in a system.
    case wait

    var unaccepted: PairedMachines.Unaccepted {
        switch self {
        case .fail: .fail
        case .discard: .discard
        case .wait: .wait
        }
    }
}

/// One statement of a pair: a wire or a rule.
public protocol PairComponent: Sendable {}
extension InvDecl: PairComponent {}
extension ReachableDecl: PairComponent {}
extension TemporalDecl: PairComponent {}

/// A wire: an effect of one machine arrives as an action of the other.
public struct PairedDelivery: PairComponent {
    fileprivate let wire: PairedMachines.Wire
}

/// A generated receiver action and the ordered types of its delivered payload.
/// Author a wire with the receiver's generated `Action.Delivery` member.
public struct DeliveryAction<Action: Hashable & Sendable, each Value>: Sendable {
    fileprivate let formalLabel: String

    /// Implementation entry point for generated delivery members. The generated declaration provides the case's
    /// label and constructor together. Calling this initializer directly does not establish that correspondence.
    @_documentation(visibility: internal)
    public init<Label: RawRepresentable>(_generated label: Label, declaring _: (repeat each Value) -> Action)
    where Label.RawValue == String {
        formalLabel = label.rawValue
    }
}

@resultBuilder
public enum PairBuilder {
    public static func buildExpression(_ component: some PairComponent) -> [any PairComponent] { [component] }
    public static func buildBlock(_ components: [any PairComponent]...) -> [any PairComponent] { components.flatMap { $0 } }
}

private func wire(_ call: TransitionEffectCall?, toward receiver: PairedMachines.Sender, action: String,
                  unaccepted: UnacceptedDelivery) -> PairedDelivery {
    let signature = call.flatMap { IssuedTransitionEffect($0.append)?.signature } ?? ""
    return PairedDelivery(wire: .init(from: receiver == .first ? .second : .first, effect: signature, action: action,
        unaccepted: unaccepted.unaccepted))
}

// swiftlint:disable identifier_name

/// Delivers an effect of one machine of a pair to the other machine as one of its actions.
///
/// Messages keep their order in each direction. They are never lost or duplicated, and they may wait.
public func Deliver<Receiver: ModelDefinition>(
    _ effect: () -> TransitionEffectCall, to receiver: MachineInPair<Receiver>, as action: Receiver.Action,
    unaccepted: UnacceptedDelivery = .fail
) -> PairedDelivery where Receiver.Action: RawRepresentable, Receiver.Action.RawValue == String {
    wire(effect(), toward: receiver.sender, action: action.rawValue, unaccepted: unaccepted)
}

/// Delivers an effect with arguments to an action that takes the same arguments: `as: Model.Action.Delivery.name`.
public func Deliver<Receiver: ModelDefinition, each Value: TLAValueType>(
    _ effect: (repeat Expr<each Value>) -> TransitionEffectCall, to receiver: MachineInPair<Receiver>,
    as action: DeliveryAction<Receiver.Action, repeat each Value>, unaccepted: UnacceptedDelivery = .fail
) -> PairedDelivery {
    wire(effect(repeat Expr<each Value>(.variable("_"))), toward: receiver.sender,
        action: action.formalLabel, unaccepted: unaccepted)
}

// swiftlint:enable identifier_name

/// A rule of a pair that holds in every reachable state: `Always("Name") { condition }`.
public func Always(_ name: String, @InvariantBuilder _ body: () -> StateExpr) -> some PairComponent {
    InvDecl(reference: .init(name: name), body: body())
}
