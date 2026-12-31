// The front door of a `@Linked` member: what a model's own code may do with a member it does not own.

/// Send an action to an independent member. Replies arrive through the parent's output handler.
@dynamicMemberLookup
public struct LinkedDoor<Member: SystemMemberModel & Model>: Sendable {
    /// A physical receiver and both directions belong to one driver.
    /// The nested transport retains only the receiver's own child bindings.
    enum Binding: Sendable {
        case required
        case fresh(Member)
        case bound(Driver<Member>, WireStorage?)
    }
    let binding: Binding

    init(bound subject: _CheckedSubject<Member>, role: _LinkTarget, queues: DriverQueues?,
         current: (any PhysicalDriver)?) throws {
        let driver: Driver<Member>
        if queues == nil, let current {
            guard let installed = current as? Driver<Member> else {
                throw ModelCompositionError.typeMismatch(role.name, Driver<Member>.self, type(of: current))
            }
            driver = installed
        } else {
            driver = try Driver<Member>(subject, inbox: queues?.inbox, outbox: queues?.outbox)
        }
        binding = .bound(driver, (subject as? any LinkedProvider)?.transport)
        target = role
    }

    /// Project the same installed receiver. Never run its initializer again.
    static func subject(_ driver: Driver<Member>, child: WireStorage?) throws -> _CheckedSubject<Member> {
        if let child {
            guard let provider = _CheckedSubject<Member>.self as? any LinkedProvider.Type,
                  let subject = try provider.mounting(driver.receiver, on: child) as? _CheckedSubject<Member> else {
                throw ModelCompositionError.missingBinding(_CheckedSubject<Member>.self, "mount linked door")
            }
            return subject
        }
        guard let subject = driver.receiver as? _CheckedSubject<Member> else {
            throw ModelCompositionError.typeMismatch("linked receiver", _CheckedSubject<Member>.self, type(of: driver.receiver))
        }
        return subject
    }

    var member: Member {
        switch binding {
        case .required: preconditionFailure("A required link has no local state")
        case .fresh(let member): return member
        case .bound(let driver, _): return driver.receiver
        }
    }

    @_documentation(visibility: internal)
    public init(_requiring role: _LinkTarget) {
        binding = .required
        target = role
    }
    private var target: _LinkTarget
    var role: String { target.name }
    /// The address of an owned copy on a local or supplied link. Independent
    /// of the destination of a message sent to a linked dictionary.
    private var callerCopy: Int?
    var copyNumber: Int?
    private var outgoing: _MemberRequests?

    /// The projected access lends this door the sender's ordered output value.
    @_documentation(visibility: internal)
    public mutating func _exchangeRequests(_ requests: inout _MemberRequests?) {
        swap(&outgoing, &requests)
    }

    @_documentation(visibility: internal)
    public init(_ member: Member, role: _LinkTarget) {
        binding = .fresh(member)
        target = role
    }

    /// A property of the member, named only so that a key path can go through the door: `#check(Deli.self, copies:
    /// [\.$kitchen.cooks: 2])` bounds the copies `cooks` that the linked member `kitchen` holds. It reads nothing, because
    /// a model cannot read a member it does not own; Swift still checks that the member has the property.
    public subscript<Value>(dynamicMember _: KeyPath<Member, Value>) -> LinkedMemberPath<Value> { LinkedMemberPath() }

    /// Sends `action` to the member. It waits on the member's wire and the member takes it later, on its own: the
    /// step that sends it does not wait for it.
    public mutating func send(_ action: _CheckedSubject<Member>.Action) throws {
        // The message carries the action itself; its checked fields are the action's name and its values.
        guard !_CheckedSubject<Member>._hasReply(action) else { throw LinkedDoorError.requiresCaller }
        // The addressed driver owns its source inbox. A guard-only reception
        // does not consume room, and a newly inserted copy starts empty.
        if copyNumber != nil, case .bound(let driver, _) = binding, !driver.inbox.hasRoom(for: 1) {
            guard outgoing?.accepting == true else {
                throw Refusal(fullMailbox: "A copy's inbox has no room", demand: 1)
            }
        }
        let call = try _CheckedSubject<Member>._systemFormalCall(for: action)
        var message = TransitionEffectObservation.door(action, to: target, call: call)
        message.copyNumber = copyNumber
        _recordAuthoredEffect(message, callerCopy: callerCopy, in: &outgoing)
    }

    /// A refinement can carry the whole door to a differently named role.
    /// Only a model's own door is assigned: `$x` is read-only, so a door from `LinkedCopies[id]` is never
    /// stored, and a door these rebuild has no copy number to lose.
    @_documentation(visibility: internal)
    public func _assigned(to role: _LinkTarget) -> Self {
        precondition(copyNumber == nil, "A door of a linked copy is not stored")
        var door = self
        door.target = role
        return door
    }

    @_documentation(visibility: internal)
    public mutating func _bindCaller<Caller>(_ id: MemberID<Caller>) {
        precondition(copyNumber == nil, "Only stored doors bind their owning copy")
        callerCopy = id.number
    }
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
    static func isDoorMessage(_ request: TransitionEffectObservation) -> Bool { request.destination != nil }

    /// The action a message sent through a door carries.
    static func action<Action>(_ message: TransitionEffectObservation, as _: Action.Type) throws -> Action {
        try message.value(as: Action.self)
    }
}

/// A linked dictionary exposes membership and addressed doors.
public struct LinkedCopies<Member: SystemMemberModel & Model>: Sendable {
    private(set) var doors: [MemberID<Member>: LinkedDoor<Member>]
    private var outgoing: _MemberRequests?

    /// The projected access lends this door the sender's ordered output value.
    @_documentation(visibility: internal)
    public mutating func _exchangeRequests(_ requests: inout _MemberRequests?) {
        swap(&outgoing, &requests)
    }
    private var target: _LinkTarget
    var role: String { target.name }

    @_documentation(visibility: internal)
    public init(_ models: [MemberID<Member>: Member], role: _LinkTarget) {
        doors = models.mapValues { LinkedDoor($0, role: role) }
        target = role
    }

    init(bound: [MemberID<Member>: LinkedDoor<Member>], role: _LinkTarget) {
        doors = bound
        target = role
    }

    @_documentation(visibility: internal)
    public func _assigned(to role: _LinkTarget) -> Self {
        var copies = self
        copies.target = role
        return copies
    }

    private func addressed(_ id: MemberID<Member>) -> LinkedDoor<Member>? {
        guard var door = doors[id]?._assigned(to: target) else { return nil }
        door.copyNumber = id.number
        return door
    }

    public subscript(id: MemberID<Member>) -> LinkedDoor<Member>? {
        get { addressed(id) }
        _modify {
            var door = addressed(id)
            door?._exchangeRequests(&outgoing)
            defer { door?._exchangeRequests(&outgoing) }
            yield &door
        }
    }

    /// An existing copy keeps its state and messages.
    public mutating func insert(_ member: Member, forKey id: MemberID<Member>) {
        guard doors[id] == nil else { return }
        var copy = member
        copy._swiftTLAStartCopy()
        doors[id] = LinkedDoor(copy, role: target)
    }

    /// Removing a copy retires its outstanding calls, and a copy inserted again starts fresh (GateCore's `CopyLifetime`).
    public mutating func removeValue(forKey id: MemberID<Member>) {
        guard doors.removeValue(forKey: id) != nil else { return }
        // Preserve the removal even when a step adds the same id again.
        var reset = TransitionEffectObservation(id, named: LinkedDoorSend.effectName(role), fields: [])
        reset.destination = target
        reset.copyNumber = id.number
        _recordAuthoredEffect(reset, in: &outgoing)
    }
}
