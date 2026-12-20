// The front door of a `@Linked` member: what a model's own code may do with a member it does not own.

/// The front door of a `@Linked` member, `$chime`: the model's own code sends it actions, and the model's claims read
/// its state through `look`. Its own code cannot read the member: `@Linked` locks the property's getter.
@dynamicMemberLookup
public struct LinkedDoor<Member: SystemMemberModel>: Sendable where Member: Sendable {
    let member: Member
    let role: String
    /// The mark of the model's own part, whose step sends: see `SystemRequestMarks`.
    let sender: Int

    @_documentation(visibility: internal)
    public init(_ member: Member, role: String, sender: Int = 1) {
        self.member = member
        self.role = role
        self.sender = sender
    }

    /// Sends `action` to the member. It waits on the member's wire and the member takes it later, on its own: the
    /// step that sends it does not wait for it.
    public func send(_ action: Member.Machine.Action) throws {
        // The message carries the action itself; its checked fields are the action's name and its values.
        let call = try Member.Machine._systemFormalCall(for: action)
        let fields = [OutputField("action", TLAValue.string(call.name))]
            + call.arguments.enumerated().map { OutputField("value\($0.offset + 1)", $0.element) }
        let message = TransitionEffectObservation(action, named: LinkedDoorSend.effectName(role), fields: fields)
        // The own part is the first box of its model: a step of the model's own marks it, also two walls in.
        _ = _recordAuthoredEffect(message, requester: sender, arriving: nil)
    }

    /// The member's state at `path`, for a claim to read with `look`.
    public subscript<Value>(dynamicMember path: KeyPath<Member, Value>) -> Observed<Value> {
        Observed(value: member[keyPath: path])
    }
}

/// A value of a `@Linked` member's state, as its door shows it. Only a claim opens it, with `look`.
public struct Observed<Value> {
    let value: Value
}

/// The value a claim reads through a `@Linked` member's door: `look($chime.heard)`. The model's own code may not call
/// it: it learns about a linked member only from the member's outputs.
public func look<Value>(_ observed: Observed<Value>) -> Value {
    observed.value
}

public enum LinkedDoorError: Error, Equatable, Sendable {
    /// The member's actions cannot be named for a wire: a model with members cannot be sent to yet.
    case cannotSend(String)
}

/// How a message sent through a door waits on its wire: the request `_send_<role>` with the action's name first.
enum LinkedDoorSend {
    static func effectName(_ role: String) -> String { "_send_" + role }

    /// Whether `request` is a message sent through a door, not an output of the model that sent it.
    static func isDoorMessage(_ request: TransitionEffectObservation) -> Bool { request.baseName.hasPrefix("_send_") }

    /// The action a message sent through a door carries.
    static func action<Action>(_ message: TransitionEffectObservation, as _: Action.Type) throws -> Action {
        try message.value(as: Action.self)
    }
}
