/// A model whose members are all `@Owned`, as `_LinkedModel` drives it: the author's struct is the model's value, and
/// each step is the system machine's step on the state that struct holds, loaded back into the struct. The macro writes
/// the conformance's members onto the author's struct and calls these.
///
/// This is the slow form of the one model protocol for holders: every step stores the struct into a machine and loads
/// it back. The macro writes the fast form, the author's methods called on the struct in place, for every step it can
/// (`SwiftBackend.inPlaceStepSource`); only the steps it cannot write yet come here.
@_documentation(visibility: internal)
public enum _OwnedHolding<Spec: SystemSpecification> {
    typealias Machine = SystemMachine<Spec>

    /// The most a step says on the model's one link (to its holder) when no bound is known: more than any mailbox
    /// holds, so a step that is held on a link never runs. The macro bounds each own action and each member's turn
    /// (`OwnedSaidCount`); only a step it cannot count, such as its own process's turn, reports this.
    public static var sends: LinkSlots { LinkSlots([_unboundedSaid]) }

    /// The machine at the state `model` holds: the model's start, with every member stored from the struct. A holder
    /// of owned members has the same boxes in every state, so any start gives the shape.
    static func machine(_ model: Spec.Model) throws -> Machine {
        try start(Spec._refinementConfiguration(of: model))._systemStored(model)
    }

    /// The model's first start for `configuration`, worked out once: building the starts checks the whole system's
    /// wiring, which costs far more than a step.
    private static func start(_ configuration: Spec.Configuration) throws -> Machine {
        let type = ObjectIdentifier(Spec.self)
        let cached = _ownedStarts.withLock { $0[type] } as? [(Spec.Configuration, Machine)] ?? []
        if let found = cached.first(where: { $0.0 == configuration }) { return found.1 }
        // A model holding copies starts with none, whatever bounds a check gives their ids: any id it is sent is a copy.
        let starts = Machine.hasFixedShape ? try Machine.initialMachines(configuration: configuration)
            : try Machine.starts(configuration: configuration, pools: SystemLinkReference.enclosing?.pools ?? MemberIDPools.current)
        guard let start = starts.first else {
            preconditionFailure("A model with owned members has a start.")
        }
        _ownedStarts.withLock { $0[type] = cached + [(configuration, start)] }
        return start
    }

    /// Every inside step of the model, numbered as the system machine numbers them, in the order it tries them. Steps
    /// that run on a linked member's actor (`SystemStepLayout.exempt`) are not the model's own turns.
    @inlinable
    public static func turns<E: Error>(of model: Spec.Model, _ visit: (Int) throws(E) -> Void) throws(E) {
        for number in numbers { try visit(number) }
    }

    /// The model's turns. Worked out from the system's layout, so the struct keeps them (`_swiftTLATurnNumbers`).
    public static var numbers: [Int] {
        let layout = Machine.initialLayout
        return (1..<layout.count + 1).filter { !layout.exempt.contains($0) }
    }

    /// Whether the model has the same turns in every state: it holds no copies, at any depth. Otherwise the struct
    /// lists its turns in each state (`_visitOwnedTurns`).
    public static var hasFixedShape: Bool { Machine.hasFixedShape }

    /// The model's turns (`numbers`), each with the member box that takes it and the member's own turn number. A
    /// holder of owned members has no wires, so every inside step is a member's turn.
    public static var turns: [_OwnedTurn] {
        let places = Machine.initialLayout.memberCounts.enumerated().flatMap { box, count in (0..<count).map { (box, $0 + 1) } }
        return numbers.map { _OwnedTurn(number: $0, box: places[$0 - 1].0, turn: places[$0 - 1].1) }
    }

    /// Takes inside step `turn` on `model`: the model after it and what left it, or nil, with `model` unchanged, when
    /// the step can't run. A step with several outcomes takes the run's pick (`ChoicePicker`).
    public static func take(_ turn: Int, on model: inout Spec.Model) -> [Spec.Output]? {
        step(&model, turn: true) { try $0._systemInsideSteps(turn).map { ($0.member, $0.requests) } }
    }

    /// Takes `input` on `model`, as a message the model is sent: it does not wait for the model's own turns.
    public static func apply(_ input: Spec.Action, on model: inout Spec.Model) -> [Spec.Output]? {
        step(&model, turn: false) { try $0._systemSteps(for: input).map { ($0.member, $0.requests) } }
    }

    private static func step(
        _ model: inout Spec.Model, turn: Bool, _ outcomes: (Machine) throws -> [(Machine, [TransitionEffectObservation])]
    ) -> [Spec.Output]? {
        _OwnedHoldingFallbacks.counted?.withLock { $0 += 1 }
        guard let machine = try? machine(model), var found = try? outcomes(machine) else { return nil }
        // A turn that changes nothing and says nothing, such as a finished process's, is no step: the check sees no
        // move there either. An input that changes nothing was still taken.
        if turn { found.removeAll { $0.1.isEmpty && $0.0.snapshot == machine.snapshot } }
        guard !found.isEmpty else { return nil }
        let (after, requests) = found[_heldPick(below: found.count)]
        guard let next = try? after._systemModel(), let said = try? requests.map(Spec.output) else { return nil }
        model = next
        return said
    }
}

/// What the composer reads of a model whose members are all `@Owned` (`_LinkedComposable`): its own part's state and
/// export, and each member's as the member gives it (`_ownedKey`, `_ownedFormal`). Owned members live inside their
/// holder, so its state and its export hold theirs. The holder's system machine is not built for it: a holder of copies
/// that hold members has none (`copiesNotBuilt`).
extension _OwnedHolding {
    /// The model's state, for telling states apart: its own part's, then each member's, in the order declared. `own` is
    /// the machine of its own part (`OwnMachine`); a member that gives no state of its own (nil) leaves the whole state
    /// to the system machine.
    public static func key<Own: SystemMemberMachine>(_ model: Spec.Model, own _: Own.Type, members: [AnyHashable?]) -> AnyHashable
    where Own.SystemModel == Spec.Model {
        let found = members.compactMap(\.self)
        guard found.count == members.count, let own = ownMachine(model, Own.self) else { return key(model) }
        return AnyHashable([AnyHashable(own.snapshot)] + found)
    }

    /// The model's state as the export writes it: its own part's fields, and a field for each member, under its role,
    /// with the member's record (a dictionary of copies: a function from each copy's id to its record).
    public static func formal<Own: SystemMemberMachine>(_ model: Spec.Model, own _: Own.Type, members: [(String, TLAValue?)])
        -> TLAValue where Own.SystemModel == Spec.Model {
        let found = members.compactMap { role, value in value.map { TLARecord.Field(role, $0) } }
        guard found.count == members.count, let own = ownMachine(model, Own.self),
              let projection = try? own.formalProjection(of: own.snapshot),
              case .record(let fields) = _LinkedFormal.record(projection) else { return formal(model) }
        return .record(TLARecord(fields.fields + found))
    }

    /// The machine of the model's own part at the state `model` holds: its start, stored from the struct.
    private static func ownMachine<Own: SystemMemberMachine>(_ model: Spec.Model, _: Own.Type) -> Own?
    where Own.SystemModel == Spec.Model {
        try? ownStart(Spec._refinementConfiguration(of: model), Own.self)?._systemStored(model)
    }

    /// The own part's first start for `configuration`, worked out once. The own part is box 0, and it needs no link.
    private static func ownStart<Own: SystemMemberMachine>(_ configuration: Spec.Configuration, _: Own.Type) throws -> Own? {
        let type = ObjectIdentifier(Own.self)
        let cached = _ownedStarts.withLock { $0[type] } as? [(Spec.Configuration, Own)] ?? []
        if let found = cached.first(where: { $0.0 == configuration }) { return found.1 }
        let context = SystemLinkReference.Start(supplied: [], pools: SystemLinkReference.enclosing?.pools ?? MemberIDPools.current)
        let starts = try SystemLinkReference.$enclosing.withValue(context) { try Spec.members[0].initial(configuration) }
        guard let start = try starts.first?.machine(as: Own.self) else { return nil }
        _ownedStarts.withLock { $0[type] = cached + [(configuration, start)] }
        return start
    }

    /// The model's state, for telling states apart, as its system machine holds it.
    public static func key(_ model: Spec.Model) -> AnyHashable {
        guard let machine = try? machine(model) else { preconditionFailure("A model with owned members loads its machine.") }
        return AnyHashable(machine.snapshot)
    }

    /// The model's state as its system machine's export writes it, its members' fields included.
    public static func formal(_ model: Spec.Model) -> TLAValue {
        let machine = try? machine(model)
        return _LinkedFormal.record(machine.flatMap { try? $0.formalProjection(of: $0.snapshot) })
    }

    /// A turn's name: the member that takes it and the member's own turn number.
    public static func name(_ turn: _OwnedTurn) -> String {
        let member = Spec.members[turn.box].role + (turn.copy.map { "[\($0)]" } ?? "")
        return "\(member).\(turn.inner.first.map { "\($0.box).\($0.turn)" } ?? String(turn.turn))"
    }
}

/// Counts the steps that take the slow path (`_OwnedHolding.step`), for the tests that hold a model to its in-place
/// steps: each counts its own task's.
enum _OwnedHoldingFallbacks {
    @TaskLocal static var counted: Locked<Int>?

    /// Runs `body`, and how many of its steps took the slow path.
    static func count<Result>(_ body: () throws -> Result) rethrows -> (result: Result, fallbacks: Int) {
        let counter = Locked(0)
        let result = try $counted.withValue(counter) { try body() }
        return (result, counter.withLock { $0 })
    }
}

/// Each owned holder's first start for each configuration, by its system (`_OwnedHolding.start`), and its own part's,
/// by its own machine (`_OwnedHolding.ownStart`).
private let _ownedStarts = Locked<[ObjectIdentifier: any Sendable]>([:])

/// Runs one step the struct takes in place: its answer, false when a `#when` refused it before any write, nil when the
/// step is not in place.
@_documentation(visibility: internal)
@inlinable
public func _stepInPlace(_ step: () throws -> Bool?) -> Bool? {
    do {
        return try step()
    } catch let error {
        if _isRefusal(error) { return false }
        _failInPlaceStep(error)
    }
}

/// Whether `error` is a refusal. It compares the error's type rather than casting it: a refused step is the common
/// case of a run that tries every turn, and a dynamic cast costs more than the step's own work.
@inlinable
func _isRefusal(_ error: any Error) -> Bool { type(of: error) == Refused.self }

/// A step the struct took in place threw an error that is not a refusal: an author's `throw`, or a failed `@Outputs`
/// method. `_LinkedModel`'s steps cannot throw yet, and the struct may be half written, so the run stops here.
@_documentation(visibility: internal)
public func _failInPlaceStep(_ error: any Error) -> Never {
    preconditionFailure("A step of the model failed: \(error)")
}

/// A turn of a holder's own process whose `@Step` uses a member, and which the own part's machine cannot take in place:
/// that machine holds the step with an empty body, so the slow path would take a different step. The macro lets such a
/// step through only when its turn runs in place.
@_documentation(visibility: internal)
public func _ownStepNotInPlace(_ turn: Int) -> Never {
    preconditionFailure("The process turn \(turn) uses a member and does not run in place")
}

/// One turn of a model that holds owned members (`_LinkedModel._Turn`): its number, as the system machine numbers its
/// inside steps in the state it was listed in, and the member box and member turn that take it, so the step finds its
/// member without a lookup. In a dictionary of copies, `copy` is the number of the copy's id; a member whose turns
/// change from state to state (it holds copies) names its own turn in `inner`. A turn is the same value in every state
/// that has it: `number` moves when a copy comes or goes, so it is no part of the turn's identity.
public struct _OwnedTurn: Hashable, Sendable, CustomStringConvertible {
    public let number: Int
    public let box: Int
    public let turn: Int
    public let copy: Int?
    public let inner: [_OwnedTurn]

    @usableFromInline
    init(number: Int, box: Int, turn: Int, copy: Int? = nil, inner: [_OwnedTurn] = []) {
        self.number = number
        self.box = box
        self.turn = turn
        self.copy = copy
        self.inner = inner
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.box == rhs.box && lhs.turn == rhs.turn && lhs.copy == rhs.copy && lhs.inner == rhs.inner
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(box)
        hasher.combine(turn)
        hasher.combine(copy)
        hasher.combine(inner)
    }

    public var description: String { String(number) }

    /// Turn `turn` of a model's own process, box 0, numbered as its own machine numbers it.
    @_documentation(visibility: internal)
    public static func _own(_ turn: Int) -> Self { Self(number: turn, box: 0, turn: turn) }
}

/// Lists the turns of the member `model`, box `box` of its holder (`copy`: the id number of a copy), numbering them from
/// `number` as the holder's system machine numbers its inside steps in this state. A member that holds owned members
/// lists its own (`SystemMemberMachine._ownedTurns`), each the holder's turn's `inner`; any other has turns 1 through
/// its count.
@_documentation(visibility: internal)
@inlinable
public func _visitOwnedTurns<Machine: SystemMemberMachine, E: Error>(
    _: Machine.Type, _ model: Machine.SystemModel, box: Int, copy: Int?, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) {
    if let inner = Machine._ownedTurns(of: model) {
        for turn in inner {
            try visit(_OwnedTurn(number: number, box: box, turn: turn.number, copy: copy, inner: [turn]))
            number += 1
        }
        return
    }
    let count = Machine._systemInsideStepCount
    guard count > 0 else { return }
    for turn in 1...count {
        try visit(_OwnedTurn(number: number, box: box, turn: turn, copy: copy))
        number += 1
    }
}

/// Lists the turns of each copy in `copies`, box `box` of its holder, the copies in the order of their ids.
@_documentation(visibility: internal)
@inlinable
public func _visitOwnedCopyTurns<Machine: SystemMemberMachine, E: Error>(
    _: Machine.Type, _ copies: [MemberID<Machine.SystemModel>: Machine.SystemModel], box: Int, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) {
    for id in _sortedCopyIDs(copies.keys) {
        try _visitOwnedTurns(Machine.self, copies[id]!, box: box, copy: id.number, number: &number, visit)
    }
}

/// Takes `turn` on the member `model` in place: true when it ran, false when it cannot run here, nil when it is not
/// in place.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Machine: SystemMemberMachine>(_: Machine.Type, _ turn: _OwnedTurn,
                                                         on model: inout Machine.SystemModel) throws -> Bool? {
    if let inner = turn.inner.first { return Machine._ownedTake(inner, on: &model) }
    return try Machine._authoredTurn(turn.turn, on: &model)
}

/// Takes `turn` on its copy in `copies` in place: false when the copy is gone or cannot take it, nil when it is not
/// in place.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedCopyTurn<Machine: SystemMemberMachine>(
    _: Machine.Type, _ turn: _OwnedTurn, on copies: inout [MemberID<Machine.SystemModel>: Machine.SystemModel]
) throws -> Bool? {
    guard let number = turn.copy else { return nil }
    let id = MemberID<Machine.SystemModel>(number: number)
    guard copies[id] != nil else { return false }
    return try _attributingToOwnedCopy(id) { try _takeOwnedTurn(Machine.self, turn, on: &copies[id]!) }
}

/// Runs `body`, a step of the owned copy `id` alone, and names the copy as the sender of each message it sent through
/// a door of its own (`_AuthoredRequest.copy`), for whoever runs the step.
@_documentation(visibility: internal)
public func _attributingToOwnedCopy<Member, Result>(_ id: MemberID<Member>, _ body: () throws -> Result) rethrows -> Result {
    guard let log = _AuthoredEffectLog.current else { return try body() }
    let start = log.count
    defer { log.attribute(since: start) { _ in _CopySender(id) } }
    return try body()
}

/// An access to a dictionary of owned copies inside a step of their holder (`_beginOwnedCopiesAccess`): where the
/// step's requests stood, and the copies' marks as the access gave them.
struct _OwnedCopiesAccess: Sendable {
    let model: ObjectIdentifier
    let start: Int
    /// The mark of the dictionary: copy `place` among the ids in order is marked `SystemRequestMarks.mark(base, box: place)`.
    let base: Int
    let ids: [Int]

    /// The place of the copy whose door made a request marked `mark`: a copy's doors mark below the copy's own mark.
    func place(of mark: Int) -> Int? {
        let radix = SystemRequestMarks.radix
        var rest = mark / radix
        while rest > 0 {
            let place = rest % radix - 1
            if rest / radix == base, ids.indices.contains(place) { return place }
            rest /= radix
        }
        return nil
    }
}

/// Opens an access to the owned copies `copies`, which the holder's property marked from `base` just before
/// (`_systemRequestingCopies`), in a step run with a log of its requests: `_endOwnedCopiesAccess` names the copy that
/// sent each message through a door of its own during the access.
@_documentation(visibility: internal)
public func _beginOwnedCopiesAccess<Member>(_ copies: [MemberID<Member>: Member], base: Int) {
    guard let log = _AuthoredEffectLog.current else { return }
    log.open(_OwnedCopiesAccess(model: ObjectIdentifier(Member.self), start: log.count, base: base,
                                ids: _sortedCopyIDs(copies.keys).map(\.number)))
}

/// Closes the access `_beginOwnedCopiesAccess` opened: each message sent through a door during it is the copy's whose
/// mark it carries, or, unmarked, the one copy the access inserted.
@_documentation(visibility: internal)
public func _endOwnedCopiesAccess<Member>(_ copies: [MemberID<Member>: Member]) {
    guard let log = _AuthoredEffectLog.current, let access = log.close(ObjectIdentifier(Member.self)) else { return }
    let before = Set(access.ids)
    let added = copies.keys.filter { !before.contains($0.number) }
    log.attribute(since: access.start) { request in
        access.place(of: request.requester).map { _CopySender(MemberID<Member>(number: access.ids[$0])) }
            ?? (added.count == 1 ? _CopySender(added[0]) : nil)
    }
}

/// The state of the owned member `member`, as it tells its states apart (`_LinkedComposable._linkedKey`): nil for a
/// member that is no `_LinkedComposable`, whose state only its holder's system machine holds.
@_documentation(visibility: internal)
@inlinable
public func _ownedKey<Member>(_ member: Member) -> AnyHashable? {
    (member as? any _LinkedComposable)?._linkedKey
}

/// The state of a dictionary of owned copies: each copy's (`_ownedKey`), by its id.
@_documentation(visibility: internal)
@inlinable
public func _ownedCopiesKey<Member>(_ copies: [MemberID<Member>: Member]) -> AnyHashable? {
    var keys: [Int: AnyHashable] = [:]
    for (id, copy) in copies {
        guard let key = _ownedKey(copy) else { return nil }
        keys[id.number] = key
    }
    return AnyHashable(keys)
}

/// The owned member `member` as the export writes it (`_LinkedComposable._linkedFormal`): nil for a member that is no
/// `_LinkedComposable`.
@_documentation(visibility: internal)
@inlinable
public func _ownedFormal<Member>(_ member: Member) -> TLAValue? {
    (member as? any _LinkedComposable)?._linkedFormal
}

/// A dictionary of owned copies as the export writes it: a function from each copy's id to the copy's record.
@_documentation(visibility: internal)
@inlinable
public func _ownedCopiesFormal<Member>(_ copies: [MemberID<Member>: Member]) -> TLAValue? {
    var values: [TLAValue: TLAValue] = [:]
    for (id, copy) in copies {
        guard let value = _ownedFormal(copy) else { return nil }
        values[id.tlaValue] = value
    }
    return .function(values)
}

/// The count of a step that says more than any mailbox holds: no bound is known.
public let _unboundedSaid = Int(Int32.max)

/// The most one call of the action written `action` says to the holder of the owned member `Member`
/// (`_LinkedModel._mostSaid(byAction:)`): unbounded for a member that does not count it.
@_documentation(visibility: internal)
public func _ownedSaid<Member>(by _: Member.Type, action: String) -> Int {
    (Member.self as? any _LinkedModel.Type)?._mostSaid(byAction: action) ?? _unboundedSaid
}

/// The most the turn `turn` of an owned member `Member` says to its holder: the member's own count of its turn
/// (`_LinkedModel._sends(_:)`), unbounded for a member that is no `_LinkedModel`.
@_documentation(visibility: internal)
public func _ownedTurnSaid<Member>(_: Member.Type, _ turn: _OwnedTurn) -> Int {
    guard let model = Member.self as? any _LinkedModel.Type else { return _unboundedSaid }
    return _turnSaid(model, turn)
}

private func _turnSaid<Model: _LinkedModel>(_: Model.Type, _ turn: _OwnedTurn) -> Int {
    // A member that holds owned members names its own turn (`inner`); any other numbers it.
    if let inner = turn.inner.first, let said = Model._heldTurnSaid(inner) { return said }
    if let inner = turn.inner.first as? Model._Turn { return Model._sends(inner)[0] }
    if let number = turn.turn as? Model._Turn { return Model._sends(number)[0] }
    return _unboundedSaid
}

/// Counts added, no count past unbounded.
@_documentation(visibility: internal)
public func _saidSum(_ counts: Int...) -> Int { Swift.min(counts.reduce(0) { Swift.min($0 + $1, _unboundedSaid) }, _unboundedSaid) }

/// The largest of counts.
@_documentation(visibility: internal)
public func _saidLargest(_ counts: Int...) -> Int { counts.max() ?? 0 }

/// Counts multiplied, no count past unbounded.
@_documentation(visibility: internal)
public func _saidTimes(_ left: Int, _ right: Int) -> Int {
    let (product, overflow) = left.multipliedReportingOverflow(by: right)
    return overflow ? _unboundedSaid : Swift.min(product, _unboundedSaid)
}

/// Takes the turn `turn` of the own part's machine `Own` on `model` through that machine, loaded from the struct and
/// stored back (`_HeldMachine._heldTake`): true when it ran, false when it cannot run, nil when `Own` takes no turn
/// on a struct of this type.
@_documentation(visibility: internal)
public func _takeHeldTurn<Own, Model>(_: Own.Type, _ turn: Int, on model: inout Model) -> Bool? {
    guard let held = Own.self as? any _HeldMachine.Type else { return nil }
    return _takeOpenedHeldTurn(held, turn, on: &model)
}

private func _takeOpenedHeldTurn<Held: _HeldMachine, Model>(_: Held.Type, _ turn: Int, on model: inout Model) -> Bool? {
    guard var typed = model as? Held.HeldModel else { return nil }
    guard Held._heldTake(turn, on: &typed) else { return false }
    guard let back = typed as? Model else { return nil }
    model = back
    return true
}
