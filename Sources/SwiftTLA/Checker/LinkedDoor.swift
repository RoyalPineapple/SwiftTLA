// The front door of a `@Linked` member: what a model's own code may do with a member it does not own.

/// The front door of a `@Linked` member, `$chime`: the model's own code sends it actions, and the model's claims read
/// its state through `look`. Its own code cannot read the member: `@Linked` locks the property's getter.
@dynamicMemberLookup
public struct LinkedDoor<Member: SystemMemberModel>: Sendable where Member: Sendable {
    let member: Member
    let role: String
    /// The mark of the model's own part, whose step sends: see `SystemRequestMarks`.
    let sender: Int
    var copyNumber: Int?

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
        var message = TransitionEffectObservation(action, named: LinkedDoorSend.effectName(role), fields: fields)
        message.copyNumber = copyNumber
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

/// A linked dictionary exposes membership and addressed doors. Only claims can read a copy's fields.
public struct LinkedCopies<Member: SystemMemberModel & Sendable>: Sendable {
    var models: [MemberID<Member>: Member]
    let role: String
    var sender = 1

    @_documentation(visibility: internal)
    public init(_ models: [MemberID<Member>: Member], role: String) {
        self.models = models
        self.role = role
    }

    @_documentation(visibility: internal)
    public func _assigned(to role: String) -> Self { Self(models, role: role) }

    @_documentation(visibility: internal)
    public mutating func _mark(_ sender: Int) { self.sender = sender }

    public subscript(id: MemberID<Member>) -> LinkedDoor<Member>? {
        guard let member = models[id] else { return nil }
        var door = LinkedDoor(member, role: role, sender: sender)
        door.copyNumber = id.number
        return door
    }

    /// An existing copy keeps its state and messages.
    public mutating func insert(_ member: Member, forKey id: MemberID<Member>) {
        if models[id] == nil { models[id] = member }
    }

    public mutating func removeValue(forKey id: MemberID<Member>) {
        guard models.removeValue(forKey: id) != nil else { return }
        // Preserve the removal even when a step adds the same id again.
        var reset = TransitionEffectObservation(id, named: LinkedDoorSend.effectName(role), fields: [])
        reset.copyNumber = id.number
        _ = _recordAuthoredEffect(reset, requester: sender, arriving: nil)
    }
}
