// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    // The step's choice script also keeps its `randomElement(from:)` draws and printed values (`ChoiceScript.runScope`).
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

/// The value of an action argument that the machine holds with its declaration.
@_documentation(visibility: internal)
@inlinable
public func _authoredArgument<Origin: _NativeFieldOrigin>(_ argument: _NativeFieldValue<Origin>) -> Origin.Value {
    argument.value
}

/// Marks one call of an author's method. The machine writes `try _authoredStep(model.method())` for every method:
/// a method that cannot throw needs no `try` of its own, and this function gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredStep(_ step: Void) throws {}

/// One request the author's code made through `effects`, with the model that made it: the `requester` mark of the
/// struct whose `effects` it called. A model's own machine leaves every mark at 0. A step of a model's own action marks
/// the model's own part and each member with its box (`SystemMemberMachine._systemRequesting`), so that a request a
/// member makes inside the own action is the member's.
struct _AuthoredRequest: Sendable {
    let requester: Int
    let row: TransitionEffectObservation
}

/// The requests the author's method made through `effects` during one run, in order.
@_documentation(visibility: internal)
public final class _AuthoredEffectLog: Sendable {
    @TaskLocal static var current: _AuthoredEffectLog?
    private let rows = Locked<[_AuthoredRequest]>([])

    init() {}

    func takeRequests() -> [_AuthoredRequest] {
        rows.withLock { rows in
            defer { rows.removeAll(keepingCapacity: true) }
            return rows
        }
    }

    func append(_ request: _AuthoredRequest) { rows.withLock { $0.append(request) } }
}

/// Records one request of the model marked `requester`. The `effects` member of a model calls it from inside an action.
@_documentation(visibility: internal)
public func _recordAuthoredEffect(_ signature: String, _ arguments: [TransitionEffectObservation.Argument],
                                  requester: Int = 0) {
    guard let log = _AuthoredEffectLog.current else {
        preconditionFailure("An action asks for an effect only while its machine runs it. Send the action to the machine.")
    }
    log.append(_AuthoredRequest(requester: requester, row: .init(signature: signature, arguments: arguments)))
}

/// `_forEachAuthoredSuccessor` for a model with effects: `visit` also gets the requests of the run that left the state.
@_documentation(visibility: internal)
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, effects visit: (Model, [TransitionEffectObservation]) throws -> Void
) throws {
    try _forEachAuthoredSuccessor(of: model, body, requests: { try visit($0, $1.map(\.row)) })
}

/// `_forEachAuthoredSuccessor` that gives `visit` each request of the run with the model that made it.
func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, requests visit: (Model, [_AuthoredRequest]) throws -> Void
) throws {
    let log = _AuthoredEffectLog()
    try _AuthoredEffectLog.$current.withValue(log) {
        try forEachSuccessor(of: model, { model in
            // A refused run can leave requests behind. Each run starts with none.
            _ = log.takeRequests()
            try body(&model)
        }, { try visit($0, log.takeRequests()) })
    }
}

/// What the author's struct reads to answer `isEnabled(.action(...))` while the machine runs one of its steps.
enum _AuthoredEnabledness {
    @TaskLocal static var current: (@Sendable (Any) throws -> Bool)?
    @TaskLocal static var next: (@Sendable () throws -> Bool)?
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

/// Runs `body`, a claim of the author's struct, with `answer` as the answer to `isEnabled(.action(...))` and `next` as
/// the answer to `isEnabled(.next)`: whether some action of the model can step from the claim's state.
@_documentation(visibility: internal)
public func _withAuthoredEnabledness<Action, Result>(
    _ answer: @escaping @Sendable (Action) throws -> Bool, next: @escaping @Sendable () throws -> Bool,
    _ body: () throws -> Result
) rethrows -> Result {
    try _AuthoredEnabledness.$next.withValue(next) {
        try _withAuthoredEnabledness(answer, body)
    }
}

/// `isEnabled(.next)` in the author's struct: whether some action could run from the state of the claim the machine
/// checks. A failure stops the program, as it does in a step.
@_documentation(visibility: internal)
public func _authoredIsNextEnabled() -> Bool {
    guard let answer = _AuthoredEnabledness.next else {
        preconditionFailure("isEnabled(.next) has an answer while the generated machine checks a claim of this model.")
    }
    do {
        return try answer()
    } catch {
        preconditionFailure("isEnabled(.next) failed: \(error)")
    }
}

/// `isEnabled(.action(...))` in the author's struct: whether the action could run from the state the step started in.
/// A failure stops the program, as it does in a step: an answer of false would hide it.
@_documentation(visibility: internal)
public func _authoredIsEnabled<Action>(_ action: Action) -> Bool {
    guard let answer = _AuthoredEnabledness.current else {
        preconditionFailure("isEnabled(_:) has an answer while the generated machine runs a step of this model.")
    }
    do {
        return try answer(action)
    } catch {
        preconditionFailure("isEnabled(_:) failed: \(error)")
    }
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

/// A member of `domain` from the system's random generator, as TLC's `RandomElement` draws one.
func anyMember<Member>(of domain: Set<Member>) -> Member {
    // The owner's rule: a partial operation stops the program, and the process that runs the check reports it.
    guard let member = domain.randomElement() else {
        preconditionFailure("randomElement(from:) needs a nonempty set; this set is empty, so it has no member to give.")
    }
    return member
}

/// Writes one value that `printValue` prints, where TLC's `Print` and `PrintT` write it: to standard output.
func printAuthoredValue(_ value: TLAValue) {
    let text = value.description
    if let scope = ChoiceScript.current?.runScope, !scope.admits(printing: text) { return }
    Swift.print(text)
}

extension TransitionEffectObservation.Argument {
    /// The four lanes that the machine's state keeps for one argument.
    @_documentation(visibility: internal)
    public var _lanes: (tag: Int, integer: Int, string: String, boolean: Bool) {
        switch self {
        case .integer(let value): (0, value, "", false)
        case .string(let value): (1, 0, value, false)
        case .boolean(let value): (2, 0, "", value)
        }
    }
}

/// The result of one call of an author's turn method. Like `_authoredStep`, it gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredResult<Result>(_ result: Result) throws -> Result { result }

/// The text of an effect request as the machine's state stores text: a Swift string in some machines, a formal string in others.
@_documentation(visibility: internal)
public func _authoredEffectText(_ text: String) -> String { text }

@_documentation(visibility: internal)
public func _authoredEffectText(_ text: String) -> _NativeString { _NativeString(sourceString: text) }
