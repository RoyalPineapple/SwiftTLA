import Foundation
import Synchronization

// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
/// Each run is under the record of its asserts: `sites` are the asserts the step's claims know (nil: any assert counts),
/// and a false assert no claim knows fails the step at its line.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, sites: [AuthoredBranchLocation]? = [],
    _ body: (inout Model) throws -> Void,
    _ visit: (Model) throws -> Void
) throws {
    guard !_AuthoredAssertions.live else {
        return try forEachSuccessor(of: model, body, visit)
    }
    let log = _AuthoredAssertions(sites: sites)
    try forEachSuccessor(of: model, { model in try _checkingAssertions(log) { try body(&model) } }, visit)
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

/// One send, bound to its enclosing member roles when it occurs. A dictionary
/// caller's real id is separate from the destination in the outgoing message.
@_documentation(visibility: internal)
public struct _AuthoredRequest: Sendable {
    let owner: ArraySlice<String>
    let callerCopy: Int?
    let output: TransitionEffectObservation

    init(owner: ArraySlice<String> = [], callerCopy: Int? = nil, output: TransitionEffectObservation) {
        self.owner = owner
        self.callerCopy = callerCopy
        self.output = output
    }
}

/// The requests the author's method made through `effects` during one run, in order.
final class _AuthoredEffectLog: Sendable {
    @TaskLocal static var current: _AuthoredEffectLog?
    private struct Outgoing {
        var path: [String] = []
        var requests: [_AuthoredRequest] = []
    }
    private let pending = Locked(Outgoing())

    init() {}

    func enter(_ role: String) { pending.withLock { $0.path.append(role) } }
    func leave() { pending.withLock { _ = $0.path.removeLast() } }

    func takeRequests() -> [_AuthoredRequest] {
        pending.withLock { log in
            defer { log.requests.removeAll(keepingCapacity: true) }
            return log.requests
        }
    }

    func append(_ output: TransitionEffectObservation, callerCopy: Int? = nil) {
        pending.withLock { log in
            log.requests.append(.init(owner: log.path[...], callerCopy: callerCopy, output: output))
        }
    }

    var count: Int { pending.withLock { $0.requests.count } }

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
    preconditionFailure("Send the action to the machine: \(error)")
}

/// Passes a message the step sent through a door, or a request it awaits an answer to, to whoever runs the step
/// (`_LinkedHolding.step`): false for any other request, which is the model's own output.
@_documentation(visibility: internal)
public func _recordDoorMessage(_ request: TransitionEffectObservation) -> Bool {
    guard LinkedDoorSend.isDoorMessage(request), let log = _AuthoredEffectLog.current else { return false }
    log.append(request)
    return true
}

/// Records one send on the checked door in the current member access.
@_documentation(visibility: internal)
public func _recordAuthoredEffect(_ request: TransitionEffectObservation, callerCopy: Int? = nil,
                                  arriving: [TransitionEffectObservation]?) -> Bool {
    if let log = _AuthoredEffectLog.current {
        log.append(request, callerCopy: callerCopy)
        return false
    }
    guard let arriving else { preconditionFailure("Send the action to the machine.") }
    return arriving.count == 1 && arriving[0] == request
}

/// `_forEachAuthoredSuccessor` for a model with outputs: `visit` also gets what the run said, which `said` takes from
/// the model, after the requests it sent through doors.
/// Not inlined: Swift 6.4.2's StackNesting::fixNesting crashes on ClaimInspection.Machine._visitSuccessors when this is
/// inlined into it.
@_documentation(visibility: internal)
@inline(never)
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, sites: [AuthoredBranchLocation]? = [],
    _ body: (inout Model) throws -> Void,
    said: (inout Model) -> [TransitionEffectObservation], effects visit: (Model, [TransitionEffectObservation]) throws -> Void
) throws {
    let requests = { (model: Model, requests: [_AuthoredRequest]) in try visit(model, requests.map(\.output)) }
    guard !_AuthoredAssertions.live else {
        return try _forEachAuthoredSuccessor(of: model, body,
                                         said: said, requests: requests)
    }
    let log = _AuthoredAssertions(sites: sites)
    try _forEachAuthoredSuccessor(of: model,
                                  { model in try _checkingAssertions(log) { try body(&model) } },
                                  said: said, requests: requests)
}

/// `_forEachAuthoredSuccessor` that gives `visit` each request of the run with the model that made it. What the model
/// itself said belongs to its own role.
func _forEachAuthoredSuccessor<Model>(
    of model: Model, continuingOutput: Bool = false,
    _ body: (inout Model) throws -> Void, said: (inout Model) -> [TransitionEffectObservation],
    requests visit: (Model, [_AuthoredRequest]) throws -> Void
) throws {
    let log = _AuthoredEffectLog()
    try forEachSuccessor(of: model, continuingOutput: continuingOutput, { model in
        // Discard any requests left by a refused attempt. Arrival claims run outside the recording scope.
        _ = log.takeRequests()
        _ = log.takeFailure()
        try _AuthoredEffectLog.$current.withValue(log) { try body(&model) }
        if let failure = log.takeFailure() { throw failure }
    }, { model in
        var model = model
        let own = said(&model).map { _AuthoredRequest(output: $0) }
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

/// The false `assert`s of one run of an author's step that the checker runs: where each was, by the line and column
/// of the call's opening parenthesis, in the order they failed. Every step the checker runs has one; outside a check
/// there is none, and a false `assert` stops the program.
@usableFromInline
final class _AuthoredAssertions: Sendable {
    @TaskLocal static var current: _AuthoredAssertions?
    private let failed = Locked<[AssertionPlace]>([])
    /// The asserts the step's claims know, by where their calls are; nil when any assert of the step counts.
    let sites: [AuthoredBranchLocation]?

    @usableFromInline
    init(sites: [AuthoredBranchLocation]?) { self.sites = sites }

    /// Whether the assert in `file` (its `#fileID`) at `line` and `column` has a claim of its own.
    func knows(file: String, line: UInt, column: UInt) -> Bool {
        sites.map { $0.contains { $0.locates(file: file, line: line, column: column) } } ?? true
    }

    /// Whether the app runs this step: a false assert stops the program there, with no record.
    @TaskLocal @usableFromInline static var live = false

    struct AssertionPlace: Sendable {
        let file: String
        let line: UInt
        let column: UInt
        let message: String
        /// Whether a claim of the step checks this assert.
        let known: Bool

        /// The failure of the step the checker reports, for an assert no claim checks.
        var failure: NativeMachineEvaluationError {
            .assertionFailed(place: "\(file):\(line):\(column)", message: message)
        }
    }

    func record(_ place: AssertionPlace) { failed.withLock { $0.append(place) } }

    func take() -> [AssertionPlace] {
        failed.withLock { places in
            let taken = places
            places = []
            return taken
        }
    }

    /// The asserts already written out, so that a check that meets one in many states writes it once.
    static let written = Locked<Set<String>>([])
}

/// Assertions in authored code apply before a generic declaration acquires
/// a checking machine. A bound specialization uses the same witness.
@_documentation(visibility: internal)
public protocol _AuthoredStepAssertions {}

extension _AuthoredStepAssertions {
    /// `assert` in a model: the check sees a false condition and reports it, and a running app stops at it, in every
    /// build. Swift's `assert`, which stops only debug builds, is `Swift.assert`, which a model does not use.
    @_transparent
    public func assert(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = String(),
                       file: StaticString = #fileID, line: UInt = #line, column: UInt = #column) {
        if !condition() { _authoredAssertionFailed(message(), file: file, line: line, column: column) }
    }

    /// `assert` in a static method of a model, as in an instance method.
    @_transparent
    public static func assert(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = String(),
                              file: StaticString = #fileID, line: UInt = #line, column: UInt = #column) {
        if !condition() { _authoredAssertionFailed(message(), file: file, line: line, column: column) }
    }
}

/// A false `assert` in a model. While the checker runs a step, it is recorded and written out the first time, before
/// the step runs on: a line after it that stops the program then still has the assert named before it. The way through
/// the step has no successor; a claim of the step reports an assert it knows, and the checker reports any other as a
/// failure of the step at its line. Outside the checker's steps, as in an app, it stops the program at the author's line.
@_documentation(visibility: internal)
@inline(never)
public func _authoredAssertionFailed(_ message: String, file: StaticString, line: UInt, column: UInt) {
    let text = message.isEmpty ? "" : ": " + message
    guard let log = _AuthoredAssertions.current else { preconditionFailure("assert failed\(text)", file: file, line: line) }
    let known = log.knows(file: "\(file)", line: line, column: column)
    log.record(.init(file: "\(file)", line: line, column: column, message: message, known: known))
    let place = "\(file):\(line):\(column)"
    if _AuthoredAssertions.written.withLock({ $0.insert(place).inserted }) {
        FileHandle.standardError.write(Data("SwiftTLA: assert failed at \(place)\(text); this way through the step has no successor.\n".utf8))
    }
}

/// Runs `body`, one way through an author's step, under `log`, the record of its asserts. A false `assert` on the way
/// leaves it without a successor, as the TLA+ action guards each path; the first one counts, since the program stops
/// there. One a claim knows is the claim's to report. Any other fails the step at its line.
@usableFromInline
func _checkingAssertions(_ log: _AuthoredAssertions, _ body: () throws -> Void) throws {
    _ = log.take()
    var thrown: (any Error)?
    do { try _AuthoredAssertions.$current.withValue(log) { try body() } } catch { thrown = error }
    if let first = log.take().first {
        guard first.known else { throw first.failure }
        throw Refusal(reason: "An assert on this path fails")
    }
    if let thrown { throw thrown }
}

/// Runs `body`, an author's step taken in place while the checker composes models, under a record that knows no
/// assert: the first false one, which fails the step at its line.
func _firstFailedAssert<Result>(_ body: () throws -> Result) rethrows -> (Result, NativeMachineEvaluationError?) {
    let log = _AuthoredAssertions(sites: [])
    do {
        let result = try _AuthoredAssertions.$current.withValue(log) { try body() }
        return (result, log.take().first?.failure)
    } catch {
        // The failed assertion preceded this error. Keep its original site.
        if let first = log.take().first { throw first.failure }
        throw error
    }
}

/// Whether the assert at `site`, the opening parenthesis of its call, holds on every way through `step` that reaches
/// it, one way for each combination of choices. Only the first false assert of a way counts: the program stops there.
/// `sites` are all the asserts of the step the claims know; a `site` or `sites` the compiler could not place match any.
@_documentation(visibility: internal)
public func _assertionHolds<Model>(
    at site: AuthoredBranchLocation?, sites: [AuthoredBranchLocation]?, in model: Model, _ step: (inout Model) throws -> Void
) throws -> Bool {
    var holds = true
    try _forEachAuthoredSuccessor(of: model, { model in
        let log = _AuthoredAssertions(sites: sites)
        var thrown: (any Error)?
        do { try _AuthoredAssertions.$current.withValue(log) { try step(&model) } } catch { thrown = error }
        guard let first = log.take().first else {
            if let thrown { throw thrown }
            return
        }
        if site.map({ $0.locates(file: first.file, line: first.line, column: first.column) }) ?? true { holds = false }
        throw Refusal(reason: "An assert on this path fails")
    }, said: { _ in [] }, requests: { _, _ in })
    return holds
}

/// What the author's struct reads to answer `isEnabled(.action(...))` while the machine runs one of its steps.
enum _AuthoredEnabledness {
    enum Binding: Sendable {
        case action(@Sendable (Any) throws -> Bool)
        case owned(any CollectedEnabledness)
    }

    @TaskLocal static var current: Binding?
    static var ownerBinding: Binding? {
        guard case .owned = current else { return nil }
        return current
    }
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
    try _AuthoredEnabledness.$current.withValue(_AuthoredEnabledness.ownerBinding) {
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
    try _AuthoredEnabledness.$current.withValue(.action { action in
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
        if case .action(let answer) = _AuthoredEnabledness.current { return try answer(action) }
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
/// checker watches the original attempt only when its report requests handler details.
enum _TakenOutputs {
    struct Capture: Sendable {
        var path: [String] = []
        var taken: [HandlerInvocation] = []
    }
    private enum Scope: Sendable { case report, attempt(Locked<Capture>) }
    @TaskLocal private static var scope: Scope?

    static var recording: Bool {
        if case .report = scope { return true }
        return false
    }

    /// Nested readiness may collect a separate prefix. It must not
    /// append that prefix's requests to the surrounding attempt.
    static func isolating<R>(_ body: () throws -> R) rethrows -> R {
        let local: Scope? = recording ? .report : nil
        return try $scope.withValue(local, operation: body)
    }

    static var observer: Locked<Capture>? {
        guard case .attempt(let watch) = scope else { return nil }
        return watch
    }

    static func reporting<R>(_ body: () throws -> R) rethrows -> R {
        try $scope.withValue(.report, operation: body)
    }

    /// One attempt owns the observations, including any requests from nested accessors.
    static func capture<R>(in log: Locked<Capture>?, _ body: () throws -> R) rethrows -> R {
        guard let log else { return try body() }
        _ = watchers.add(1)
        defer { _ = watchers.add(-1) }
        return try $scope.withValue(.attempt(log), operation: body)
    }

    // Avoid reading task-local storage when there is no report in progress.
    private static let watchers = LinkCounter(0)
    static var active: Locked<Capture>? { watchers.load() == 0 ? nil : observer }

    static func record(_ output: @autoclosure () -> TransitionEffectObservation, from role: @autoclosure () -> String,
                       handler: String, location: AuthoredBranchLocation?, copy: @autoclosure () -> String? = nil) {
        guard let log = active else { return }
        let sender = role() + (copy().map { "[" + $0 + "]" } ?? "")
        let message = output()
        log.withLock {
            $0.taken.append(.init(owner: $0.path.joined(separator: "."), sender: sender,
                                  method: handler, location: location, output: message))
        }
    }
}

/// A member's own handlers run under its role. Its parent consumes
/// the member's output after the access has ended.
@_documentation(visibility: internal)
public func _enterOwned(_ role: String) {
    _AuthoredEffectLog.current?.enter(role)
    _TakenOutputs.active?.withLock { $0.path.append(role) }
}

@_documentation(visibility: internal)
public func _leaveOwned() {
    _AuthoredEffectLog.current?.leave()
    _TakenOutputs.active?.withLock { _ = $0.path.removeLast() }
}

@_documentation(visibility: internal)
public func _observeTakenOutput<Binding: _OutputBinding>(
    _ output: Binding.Output, of _: Binding, from role: String, handler: String,
    location: AuthoredBranchLocation?, copy: @autoclosure () -> String? = nil
) {
    _TakenOutputs.record(Binding._observation(output), from: role, handler: handler, location: location, copy: copy())
}
