// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    try forEachSuccessor(of: model, body, visit)
}

/// Runs `load`, the loading initializer of an author's struct, with every `#anyOf` at its first value. Swift runs a stored
/// property's written start, such as `var ready = #anyOf(0...1)`, in every initializer; the loading initializer then
/// replaces the value it took. The author's `init` does not run.
@_documentation(visibility: internal)
@inlinable
public func _buildAuthoredModel<Model>(_ load: () throws -> Model) rethrows -> Model {
    try withFirstChoices(load)
}

/// Marks one call of an author's method. The machine writes `try _authoredStep(model.method())` for every method:
/// a method that cannot throw needs no `try` of its own, and this function gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredStep(_ step: Void) throws {}

/// `_authoredStep` for a method that answers a caller, such as a holder's own action that a caller awaits, taken where
/// no caller waits: the step keeps what it wrote and drops the answer.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredStep<Answer>(_ step: Answer) throws {}

/// One request the author's code made through `effects`, with the model that made it: the `requester` mark of the
/// struct whose `effects` it called. A model's own machine leaves every mark at 0. A step of a model's own action marks
/// the model's own part and each member with its box (`SystemMemberMachine._systemRequesting`), so that a request a
/// member makes inside the own action is the member's.
struct _AuthoredRequest: Sendable {
    let requester: Int
    let output: TransitionEffectObservation
    /// The owned copy that sent the request through a door of its own, when it was sent from inside a dictionary of
    /// owned copies (`_endOwnedCopiesAccess`).
    var copy: _CopySender?

    init(requester: Int, output: TransitionEffectObservation, copy: _CopySender? = nil) {
        self.requester = requester
        self.output = output
        self.copy = copy
    }
}

/// An owned copy, by its model and the number of its id, as the sender of a request.
struct _CopySender: Hashable, Sendable {
    let model: ObjectIdentifier
    let number: Int

    init<Member>(_ id: MemberID<Member>) {
        model = ObjectIdentifier(Member.self)
        number = id.number
    }

    /// The copy's id, when it is a copy of `Member`.
    func id<Member>(of _: Member.Type) -> MemberID<Member>? {
        model == ObjectIdentifier(Member.self) ? MemberID(number: number) : nil
    }
}

/// The requests the author's method made through `effects` during one run, in order.
final class _AuthoredEffectLog: Sendable {
    @TaskLocal static var current: _AuthoredEffectLog?
    private let pending = Locked<[_AuthoredRequest]>([])

    init() {}

    func takeRequests() -> [_AuthoredRequest] {
        pending.withLock { requests in
            defer { requests.removeAll(keepingCapacity: true) }
            return requests
        }
    }

    func append(_ request: _AuthoredRequest) { pending.withLock { $0.append(request) } }

    /// The accesses to dictionaries of owned copies that are open, innermost last (`_beginOwnedCopiesAccess`).
    private let accesses = Locked<[_OwnedCopiesAccess]>([])

    func open(_ access: _OwnedCopiesAccess) { accesses.withLock { $0.append(access) } }

    /// Closes the innermost open access to a dictionary of copies of `model`, and any left open inside it by an access
    /// that threw.
    func close(_ model: ObjectIdentifier) -> _OwnedCopiesAccess? {
        accesses.withLock { open in
            guard let at = open.lastIndex(where: { $0.model == model }) else { return nil }
            defer { open.removeSubrange(at...) }
            return open[at]
        }
    }

    /// Names `copy` as the sender of each door message since the log held `start` requests that names none yet.
    func attribute(since start: Int, to copy: (_AuthoredRequest) -> _CopySender?) {
        let requests = pending.withLock { $0 }
        let named = requests.indices.dropFirst(start).compactMap { index -> (Int, _CopySender)? in
            guard requests[index].copy == nil, LinkedDoorSend.isDoorMessage(requests[index].output),
                  let sender = copy(requests[index]) else { return nil }
            return (index, sender)
        }
        guard !named.isEmpty else { return }
        pending.withLock { requests in
            for (index, sender) in named { requests[index].copy = sender }
        }
    }

    var count: Int { pending.withLock { $0.count } }

    /// Removes and returns the requests of `requester` made since the log held `start` requests.
    func take(since start: Int, requester: Int) -> [TransitionEffectObservation] {
        pending.withLock { requests in
            guard start < requests.count else { return [] }
            // A message the member sends through a door of its own stays with the member's own wires.
            func isOutput(_ request: _AuthoredRequest) -> Bool {
                request.requester == requester && !LinkedDoorSend.isDoorMessage(request.output)
            }
            let tail = requests[start...]
            let taken = tail.filter(isOutput).map(\.output)
            requests.replaceSubrange(start..., with: tail.filter { !isOutput($0) })
            return taken
        }
    }

    /// The first error of an `@Outputs` method of an owned member during the run: the step fails with it.
    private let failure = Locked<(any Error)?>(nil)

    func fail(_ error: any Error) { failure.withLock { if $0 == nil { $0 = error } } }

    func takeFailure() -> (any Error)? {
        failure.withLock { error in
            defer { error = nil }
            return error
        }
    }
}

/// An `@Outputs` method of an owned member threw: the step fails with the error once the author's method returns. The
/// method runs inside the member property's accessor, which cannot throw.
@_documentation(visibility: internal)
public func _failOwnedOutputs(_ error: any Error) {
    if let log = _AuthoredEffectLog.current { return log.fail(error) }
    guard let log = ObservedOutputs.current?.log else { preconditionFailure("Send the action to the machine: \(error)") }
    log.fail(error)
}

/// Passes a message the step sent through a door, or a request it awaits an answer to, to whoever runs the step
/// (`_LinkedHolding.step`): false for any other request, which is the model's own output.
@_documentation(visibility: internal)
public func _recordDoorMessage(_ request: TransitionEffectObservation) -> Bool {
    guard LinkedDoorSend.isDoorMessage(request), let log = _AuthoredEffectLog.current else { return false }
    log.append(_AuthoredRequest(requester: 0, output: request))
    return true
}

/// Records one request of the model marked `requester`. The `effects` member of a model calls it from inside an action.
@_documentation(visibility: internal)
public func _recordAuthoredEffect(_ request: TransitionEffectObservation, requester: Int,
                                  arriving: [TransitionEffectObservation]?) -> Bool {
    if let log = _AuthoredEffectLog.current {
        log.append(_AuthoredRequest(requester: requester, output: request))
        return false
    }
    if let log = ObservedOutputs.current?.log {
        log.append(_AuthoredRequest(requester: requester, output: request))
        return false
    }
    guard let arriving else { preconditionFailure("Send the action to the machine.") }
    return arriving.count == 1 && arriving[0] == request
}

/// `_forEachAuthoredSuccessor` for a model with outputs: `visit` also gets what the run said, which `said` takes from
/// the model, after the requests it sent through doors.
@_documentation(visibility: internal)
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, said: (inout Model) -> [TransitionEffectObservation],
    effects visit: (Model, [TransitionEffectObservation]) throws -> Void
) throws {
    try _forEachAuthoredSuccessor(of: model, body, said: said, requests: { try visit($0, $1.map(\.output)) })
}

/// `_forEachAuthoredSuccessor` that gives `visit` each request of the run with the model that made it. What the model
/// itself said (`said`) is the model's own, requester 0.
func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, said: (inout Model) -> [TransitionEffectObservation],
    requests visit: (Model, [_AuthoredRequest]) throws -> Void
) throws {
    let log = _AuthoredEffectLog()
    try forEachSuccessor(of: model, { model in
        // Discard any requests left by a refused attempt. Arrival claims run outside the recording scope.
        _ = log.takeRequests()
        _ = log.takeFailure()
        try _AuthoredEffectLog.$current.withValue(log) { try body(&model) }
        if let failure = log.takeFailure() { throw failure }
    }, { model in
        var model = model
        let own = said(&model).map { _AuthoredRequest(requester: 0, output: $0) }
        try visit(model, log.takeRequests() + own)
    })
}

/// A model with an `@Outputs` enum: what it says in a step is stored on it, typed, until the model holding it, or the
/// machine, takes it.
@_documentation(visibility: internal)
public protocol _SaysOutputs {
    associatedtype _Outputs: _OutputBinding
    var _swiftTLAOutputs: _Outputs { get set }
}

/// Takes what `model` said, as the checker and the wires carry it.
@_documentation(visibility: internal)
@inlinable
public func _takeSaid<Model: _SaysOutputs>(_ model: inout Model) -> [TransitionEffectObservation] {
    guard !model._swiftTLAOutputs._said.isEmpty else { return [] }
    defer { model._swiftTLAOutputs._said.removeAll(keepingCapacity: true) }
    return model._swiftTLAOutputs._said.map(Model._Outputs._observation)
}

/// A model without an `@Outputs` enum says nothing. The generated code names the concrete model, so Swift picks
/// this overload or the one above when it compiles, never at run time.
@_documentation(visibility: internal)
@inlinable
public func _takeSaid<Model>(_ model: inout Model) -> [TransitionEffectObservation] { [] }

/// Drops what an `@Owned` member said when its holder has no `@Outputs(of:)` method for it.
@_documentation(visibility: internal)
@inlinable
public func _dropOwnedOutputs<Member>(_ member: inout Member) {}

@_documentation(visibility: internal)
@inlinable
public func _dropOwnedOutputs<Member: _SaysOutputs>(_ member: inout Member) { member._swiftTLAOutputs._said.removeAll() }

/// A false `assert` in the machine's copy of an author's step, which stops before the program would.
struct AssertionFailure: Error {
    let site: Int
}

@_documentation(visibility: internal)
public func _authoredAssertion(_ site: Int, _ condition: Bool) throws {
    if !condition { throw AssertionFailure(site: site) }
}

/// Runs `step`, the asserting copy of the turn of `method`, on the author's struct in place. A false `assert` stops the
/// program, in every build: the turn may have written the struct already, and the check, which reports the assertion
/// at the state the turn starts from, has no step for it. A refusal or any other error passes through.
@_documentation(visibility: internal)
@inlinable
public func _assertingInPlace<Result>(_ method: String, _ step: () throws -> Result) throws -> Result {
    do {
        return try step()
    } catch let error where _isAssertionFailure(error) {
        _failAssertionInPlace(method, error)
    }
}

/// Whether `error` is a false `assert`. It compares the error's type rather than casting it, as `_isRefusal` does: a
/// refusal passes through here on every turn that cannot run.
@usableFromInline
func _isAssertionFailure(_ error: any Error) -> Bool { type(of: error) == AssertionFailure.self }

@usableFromInline
func _failAssertionInPlace(_ method: String, _ error: any Error) -> Never {
    let site = (error as? AssertionFailure).map { " (assertion \($0.site))" } ?? ""
    preconditionFailure("An assert in `\(method)` failed\(site).")
}

/// Whether assertion `site` holds on every way through `step` that reaches it, one way for each combination of choices.
/// Another assertion that fails first ends its way: the author's step does not reach this one either.
@_documentation(visibility: internal)
public func _assertionHolds<Model>(_ site: Int, in model: Model, _ step: (inout Model) throws -> Void) throws -> Bool {
    var holds = true
    try _forEachAuthoredSuccessor(of: model, { model in
        do { try step(&model) } catch let failure as AssertionFailure {
            if failure.site == site { holds = false }
            throw Refused(reason: "An assert on this path fails")
        }
    }, said: { _ in [] }, requests: { _, _ in })
    return holds
}

/// Runs `copy`, the machine's copy of the author's step, on `model` with the choices this run of the step takes, before
/// the step itself runs. A false assertion on this path refuses it: the step has no successor through these choices,
/// and every other choice keeps its own, as the TLA+ action guards each path. The copy's requests are its own.
@_documentation(visibility: internal)
public func _assertionsHold<Model>(on model: Model, _ copy: (inout Model) throws -> Void) throws {
    var scratch = model
    do {
        try _AuthoredEffectLog.$current.withValue(_AuthoredEffectLog()) { try copy(&scratch) }
    } catch is AssertionFailure {
        throw Refused(reason: "An assert on this path fails")
    }
    ChoiceScript.current?.replay()
}

/// What the author's struct reads to answer `isEnabled(.action(...))` while the machine runs one of its steps.
enum _AuthoredEnabledness {
    @TaskLocal static var current: (@Sendable (Any) throws -> Bool)?
    /// The answer while a step runs in place on the author's struct: asked of the struct itself, which still holds the
    /// state the step started in, since the compiler runs a step in place only when it asks before its first write.
    @TaskLocal static var inPlace: (@Sendable (Any, Any) throws -> Bool)?
}

/// Runs `body`, one step of the author's method on the author's struct in place, with `answer` as the answer to
/// `isEnabled(.action(...))`: `answer` gets the action and the struct, as it stands when the step asks.
@_documentation(visibility: internal)
public func _withAuthoredEnablednessInPlace<Action, Model, Result>(
    _ answer: @escaping @Sendable (Action, Model) throws -> Bool, _ body: () throws -> Result
) rethrows -> Result {
    try _AuthoredEnabledness.$current.withValue(nil) {
        try _AuthoredEnabledness.$inPlace.withValue({ action, model in
            guard let action = action as? Action, let model = model as? Model else {
                preconditionFailure("isEnabled(_:) asked about a value that is no action of this model.")
            }
            return try answer(action, model)
        }, operation: body)
    }
}

/// Runs `body`, one step of the author's method, with `answer` as the answer to `isEnabled(.action(...))`.
/// The machine's answer reads the state the step started in, as `ENABLED` in a TLA+ action does.
@_documentation(visibility: internal)
public func _withAuthoredEnabledness<Action, Result>(
    _ answer: @escaping @Sendable (Action) throws -> Bool, _ body: () throws -> Result
) rethrows -> Result {
    try _AuthoredEnabledness.$current.withValue({ action in
        guard let action = action as? Action else {
            preconditionFailure("isEnabled(_:) asked about a value that is no action of this model.")
        }
        return try answer(action)
    }, operation: body)
}

/// `isEnabled(.action(...))` in the author's struct: whether the action could run from the state the step started in.
/// A failure stops the program, as it does in a step: an answer of false would hide it.
@_documentation(visibility: internal)
public func _authoredIsEnabled<Action, Model>(_ action: Action, in model: Model) -> Bool {
    do {
        if let answer = _AuthoredEnabledness.current { return try answer(action) }
        if let answer = _AuthoredEnabledness.inPlace { return try answer(action, model) }
    } catch {
        preconditionFailure("isEnabled(_:) failed: \(error)")
    }
    preconditionFailure("isEnabled(_:) has an answer while the generated machine runs a step of this model.")
}

/// The author's struct loaded once for a state, or the error that loading it threw. Generated code names it through
/// `SwiftTLA`, so that a model's own type named `Swift` or `Result` cannot shadow it.
@_documentation(visibility: internal)
public typealias _AuthoredLoad<Model> = Result<Model, any Error>

/// Loads the author's struct once and keeps the error that loading it threw.
@_documentation(visibility: internal)
@inlinable
public func _authoredLoad<Model>(_ load: () throws -> Model) -> _AuthoredLoad<Model> {
    Result(catching: load)
}

/// Where each member of a process family stands, from the machine's stored program counter.
/// The machine stores the counter as a function from member to location; `position` names one location.
@_documentation(visibility: internal)
@inlinable
public func _authoredPositions<Locations: Sequence, Member: Hashable, Location, Position>(
    _ locations: Locations, _ position: (Location) -> Position
) -> [Member: Position] where Locations.Element == (key: Member, value: Location) {
    var positions: [Member: Position] = [:]
    for (member, location) in locations { positions[member] = position(location) }
    return positions
}

/// `_authoredPositions` for a family whose members the machine stores in a type of its own, such as an enum with no raw
/// type. `key` gives the stored key of a member, as a step computes it.
@_documentation(visibility: internal)
@inlinable
public func _authoredPositions<Stored: Hashable, Member: FiniteTLAValueDomain, Location, Position>(
    _ locations: [Stored: Location], _ position: (Location) -> Position, key: (Member) -> Stored
) -> [Member: Position] {
    var positions: [Member: Position] = [:]
    for member in Member.finiteValues {
        if let location = locations[key(member)] { positions[member] = position(location) }
    }
    return positions
}

/// `_authoredPositions` for a family whose members are an enum that the machine stores by raw value.
@_documentation(visibility: internal)
@inlinable
public func _authoredPositions<Locations: Sequence, Member: Hashable & RawRepresentable, Location, Position>(
    _ locations: Locations, _ position: (Location) -> Position
) -> [Member: Position] where Locations.Element == (key: Member.RawValue, value: Location) {
    var positions: [Member: Position] = [:]
    for (raw, location) in locations {
        guard let member = Member(rawValue: raw) else { preconditionFailure("The process family has no member \(raw).") }
        positions[member] = position(location)
    }
    return positions
}

/// The result of one call of an author's turn method. Like `_authoredStep`, it gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredResult<Result>(_ result: Result) throws -> Result { result }

/// The binding of a model's `outputs`: what it said in the current step, and how one output becomes a request.
@_documentation(visibility: internal)
public protocol _OutputBinding {
    associatedtype Output
    var _said: [Output] { get set }
    static func _observation(_ output: Output) -> TransitionEffectObservation
}

/// Who watches the outputs that `@Owned` accessors hand to `@Outputs(of:)` methods: nobody while an app runs. The
/// checker installs a watcher while it explains a trace, so that the trace names the method that took each output.
enum _TakenOutputs {
    @TaskLocal static var observer: (@Sendable (TransitionEffectObservation, Int) -> Void)?
    /// How many watchers are installed now, in any task. While none is, an accessor reads no task-local value, which
    /// costs about 200 instructions. On Apple platforms the count is behind an unfair lock (`LinkCounter`: `Atomic`
    /// needs macOS 15). It goes with the system machine's trace explanation, its only watcher.
    static let watchers = LinkCounter(0)

    /// Runs `body` with `watch` installed.
    static func watching<R>(_ watch: @escaping @Sendable (TransitionEffectObservation, Int) -> Void,
                            _ body: () throws -> R) rethrows -> R {
        _ = watchers.add(1)
        defer { _ = watchers.add(-1) }
        return try $observer.withValue(watch, operation: body)
    }
}

/// An `@Owned` member's accessor hands `output`, said by the member marked `requester`, to the model's method.
@_documentation(visibility: internal)
@inlinable
public func _observeTakenOutput<Binding: _OutputBinding>(_ output: Binding.Output, of _: Binding, requester: Int) {
    if let observer = _takenOutputObserver() { observer(Binding._observation(output), requester) }
}

@usableFromInline
func _takenOutputObserver() -> (@Sendable (TransitionEffectObservation, Int) -> Void)? {
    // The same task counts its watcher before it reads, so a count of 0 means no watcher in this task.
    guard _TakenOutputs.watchers.load() > 0 else { return nil }
    return _TakenOutputs.observer
}
