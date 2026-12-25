// The front door of a `@Linked` member: what a model's own code may do with a member it does not own.

/// Send an action to an independent member. Replies arrive through the parent's output handler.
@dynamicMemberLookup
public struct LinkedDoor<Member: SystemMemberModel>: Sendable where Member: Sendable {
    private let instance: Member?
    var member: Member {
        guard let instance else { preconditionFailure("A required link has no local state") }
        return instance
    }

    @_documentation(visibility: internal)
    public init(_requiring role: String, sender: Int = 1) {
        instance = nil
        self.role = role
        self.sender = sender
    }
    let role: String
    /// The mark of the model's own part, whose step sends: see `SystemRequestMarks`.
    let sender: Int
    var copyNumber: Int?

    /// The member as it starts: the composer builds the member's own state from it.
    @_documentation(visibility: internal)
    public var _start: Member { member }

    @_documentation(visibility: internal)
    public init(_ member: Member, role: String, sender: Int = 1) {
        instance = member
        self.role = role
        self.sender = sender
    }

    /// A property of the member, named only so that a key path can go through the door: `#check(Deli.self, copies:
    /// [\.$kitchen.cooks: 2])` bounds the copies `cooks` that the linked member `kitchen` holds. It reads nothing, because
    /// a model cannot read a member it does not own; Swift still checks that the member has the property.
    public subscript<Value>(dynamicMember _: KeyPath<Member, Value>) -> LinkedMemberPath<Value> { LinkedMemberPath() }

    /// Sends `action` to the member. It waits on the member's wire and the member takes it later, on its own: the
    /// step that sends it does not wait for it.
    public func send(_ action: Member.Machine.Action) throws {
        // A send to a copy waits for room in that copy's inbox here, where it is said: with no room the step refuses,
        // as a `#when` does. The gate keeps such a send before the step's first write.
        if let copyNumber, let room = _LinkedCopyRoom.current,
           !room(role, AnyHashable(MemberID<Member>(number: copyNumber))) {
            throw Refusal(reason: "the copy's inbox has no room")
        }
        // The message carries the action itself; its checked fields are the action's name and its values.
        guard !Member.Machine._hasReply(action) else { throw LinkedDoorError.requiresCaller }
        let call = try Member.Machine._systemFormalCall(for: action)
        let fields = [OutputField("action", TLAValue.string(call.name))]
            + call.arguments.enumerated().map { OutputField("value\($0.offset + 1)", $0.element) }
        var message = TransitionEffectObservation(action, named: LinkedDoorSend.effectName(role), fields: fields)
        message.copyNumber = copyNumber
        // The own part is the first box of its model: a step of the model's own marks it, also two walls in.
        _ = _recordAuthoredEffect(message, requester: sender, arriving: nil)
    }

    /// A refinement can carry the whole door to a differently named role.
    /// Only a model's own door is assigned or marked: `$x` is read-only, so a door from `LinkedCopies[id]` is never
    /// stored, and a door these rebuild has no copy number to lose.
    @_documentation(visibility: internal)
    public func _assigned(to role: String) -> Self {
        precondition(copyNumber == nil, "A door of a linked copy is not stored")
        return instance.map { Self($0, role: role, sender: sender) } ?? Self(_requiring: role, sender: sender)
    }

    @_documentation(visibility: internal)
    public func _requesting(_ mark: Int, sender: Int) -> Self {
        precondition(copyNumber == nil, "A door of a linked copy is not stored")
        guard let instance else { return Self(_requiring: role, sender: sender) }
        return Self(Member.Machine._systemRequesting(instance, as: mark), role: role, sender: sender)
    }
}

/// Whether a linked copy's inbox has room for one more message, as whoever runs the step reads it: the link's role
/// and the copy's id (`_LinkedModel._copy`). A copy the step inserted has no inbox yet, so it has room. Nil: nothing
/// is checked at the send (the composer checks the copy's inbox once the step has said where it sends).
@_documentation(visibility: internal)
public enum _LinkedCopyRoom {
    @TaskLocal public static var current: (@Sendable (_ role: String, _ copy: AnyHashable) -> Bool)?
}

/// A property of a linked member as a step of a key path through its door, `\.$kitchen.cooks`. It holds no value and
/// offers nothing to read.
public struct LinkedMemberPath<Value>: Sendable {
    init() {}
}

public enum LinkedDoorError: Error, Equatable, Sendable {
    /// The member's actions cannot be named for a wire: a model with members cannot be sent to yet.
    case cannotSend(String)
    case requiresCaller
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

/// A linked dictionary exposes membership and addressed doors.
public struct LinkedCopies<Member: SystemMemberModel & Sendable>: Sendable {
    var models: [MemberID<Member>: Member]
    let role: String
    var sender = 1
    /// The ids this step removed. A copy inserted again under one of them starts fresh.
    private(set) var removed: Set<MemberID<Member>> = []

    @_documentation(visibility: internal)
    public init(_ models: [MemberID<Member>: Member], role: String) {
        self.models = models
        self.role = role
    }

    @_documentation(visibility: internal)
    public func _assigned(to role: String) -> Self {
        var copies = Self(models, role: role)
        copies.sender = sender
        copies.removed = removed
        return copies
    }

    @_documentation(visibility: internal)
    public mutating func _mark(_ sender: Int) { self.sender = sender }

    /// The copies as inserted, by id: the composer starts each copy from its value here (`_LinkWiring.copies`).
    @_documentation(visibility: internal)
    public var _models: [MemberID<Member>: Member] { models }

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

    /// Removing a copy retires its outstanding calls, and a copy inserted again starts fresh (GateCore's `CopyLifetime`).
    public mutating func removeValue(forKey id: MemberID<Member>) {
        guard models.removeValue(forKey: id) != nil else { return }
        removed.insert(id)
        // Preserve the removal even when a step adds the same id again.
        var reset = TransitionEffectObservation(id, named: LinkedDoorSend.effectName(role), fields: [])
        reset.copyNumber = id.number
        _ = _recordAuthoredEffect(reset, requester: sender, arriving: nil)
    }
}
