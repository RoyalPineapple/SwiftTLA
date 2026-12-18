import SwiftTLADirect

// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    let scope = _AuthoredRunScope()
    try _AuthoredRunScope.$current.withValue(scope) {
        try SwiftTLADirect.forEachSuccessor(of: model, { model in
            scope.startRun()
            try body(&model)
        }, visit)
    }
}

/// Runs `load`, the loading initializer of an author's struct, with every `#anyOf` at its first value. Swift runs a stored
/// property's written start, such as `var ready = #anyOf(0...1)`, in every initializer; the loading initializer then
/// replaces the value it took. The author's `init` does not run.
@_documentation(visibility: internal)
@inlinable
public func _buildAuthoredModel<Model>(_ load: () throws -> Model) rethrows -> Model {
    try SwiftTLADirect.withFirstChoices(load)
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
    let scope = _AuthoredRunScope()
    try _AuthoredRunScope.$current.withValue(scope) {
        try _AuthoredEffectLog.$current.withValue(log) {
            try SwiftTLADirect.forEachSuccessor(of: model, { model in
                // A refused run can leave requests behind. Each run starts with none.
                _ = log.takeRequests()
                scope.startRun()
                try body(&model)
            }, { try visit($0, log.takeRequests()) })
        }
    }
}

/// Whether `body` completes on a copy of `model` for some combination of its choices: false when every run is refused.
///
/// A pair asks it to tell a message that the receiver's method accepts from one that it discards. The runs only
/// answer that question. The step that takes the message runs the method again, so these runs print nothing,
/// and their requests are dropped.
@_documentation(visibility: internal)
public func _authoredRunCompletes<Model>(of model: Model, _ body: (inout Model) throws -> Void) throws -> Bool {
    let scope = _AuthoredRunScope(printsValues: false)
    var completes = false
    try _AuthoredRunScope.$current.withValue(scope) {
        try _AuthoredEffectLog.$current.withValue(_AuthoredEffectLog()) {
            try SwiftTLADirect.forEachSuccessor(of: model, { model in
                scope.startRun()
                try body(&model)
            }, { _ in completes = true })
        }
    }
    return completes
}

/// What the author's struct reads to answer `isEnabled(.action(...))` while the machine runs one of its steps.
enum _AuthoredEnabledness {
    @TaskLocal static var current: (@Sendable (Any) throws -> Bool)?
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

/// What `randomElement(from:)` and `printValue` remember across the runs of one step.
///
/// A step runs the author's method again from the start for each combination of its `#oneOf` choices. The runs of one
/// step are one evaluation of the action, so the same call must give the same random member in every run, and a value
/// that an earlier run already printed is not printed again. Calls are told apart by their order in the run, as
/// `#oneOf` choices are.
@usableFromInline
final class _AuthoredRunScope: Sendable {
    @TaskLocal @usableFromInline static var current: _AuthoredRunScope?

    private struct Calls: Sendable {
        var position = 0
        var draws: [Int: any Sendable] = [:]
        var printed: Set<Printed> = []
    }

    private struct Printed: Hashable, Sendable {
        let position: Int
        let text: String
    }

    private let calls = Locked(Calls())
    /// False for runs that only ask whether the method completes: the step that follows prints the values.
    private let printsValues: Bool

    @usableFromInline
    init() { printsValues = true }

    init(printsValues: Bool) { self.printsValues = printsValues }

    /// Starts one run of the method: its calls count from the first again.
    @usableFromInline
    func startRun() { calls.withLock { $0.position = 0 } }

    /// The member this call drew in an earlier run of the step, or a new draw when there is none.
    /// A new draw is also taken when the earlier member is not in `domain`: an earlier `#oneOf` choice changed the set.
    func draw<Member: Sendable>(from domain: Set<Member>) -> Member {
        calls.withLock { calls in
            let position = calls.position
            calls.position += 1
            if let earlier = calls.draws[position] as? Member, domain.contains(earlier) { return earlier }
            let member = anyMember(of: domain)
            calls.draws[position] = member
            return member
        }
    }

    /// Whether this call prints `text`: false when an earlier run of the step printed the same text at the same call.
    func admits(printing text: String) -> Bool {
        calls.withLock { calls in
            let position = calls.position
            calls.position += 1
            return printsValues && calls.printed.insert(Printed(position: position, text: text)).inserted
        }
    }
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
    if let scope = _AuthoredRunScope.current, !scope.admits(printing: text) { return }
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

/// The author's `OneOf` from the two parts of a generated union, of which one is set.
@_documentation(visibility: internal)
@inlinable
public func _authoredOneOf<StoredFirst, StoredSecond, First: TLAValueType, Second: TLAValueType>(
    _ parts: (StoredFirst?, StoredSecond?), _ first: (StoredFirst) -> First, _ second: (StoredSecond) -> Second
) -> OneOf<First, Second> {
    if let part = parts.0 { return .first(first(part)) }
    return .second(second(parts.1!))
}

/// A generated union from the author's `OneOf`.
@_documentation(visibility: internal)
@inlinable
public func _storedOneOf<First: TLAValueType, Second: TLAValueType, Stored>(
    _ value: OneOf<First, Second>, _ first: (First) -> Stored, _ second: (Second) -> Stored
) -> Stored {
    switch value {
    case .first(let part): first(part)
    case .second(let part): second(part)
    }
}
