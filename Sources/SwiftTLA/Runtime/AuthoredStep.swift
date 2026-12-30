import Foundation
import Synchronization

// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
/// Each run is under the record of its asserts: `sites` are the asserts the step's claims know (nil: any assert counts),
/// and a false assert no claim knows fails the step at its line.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, sites: [AuthoredBranchLocation]? = [], resuming cursor: _AuthoredCursor? = nil,
    _ body: (inout Model, ChoiceScript, _AuthoredAssertions?) throws -> Void,
    _ visit: (Model, ChoiceScript) throws -> Void
) throws {
    guard let log = _AuthoredCursor.assertions(for: cursor, sites: sites) else {
        return try forEachSuccessor(of: model, resuming: cursor, { try body(&$0, $1, nil) }, visit)
    }
    try forEachSuccessor(of: model, resuming: cursor, { model, choices in
        try _checkingAssertions(log, resuming: cursor) { try body(&model, choices, $0) }
    }, visit)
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
struct _AuthoredRequest: Sendable {
    let owner: ArraySlice<Int>
    let callerCopy: Int?
    let output: TransitionEffectObservation

    init(owner: ArraySlice<Int> = [], callerCopy: Int? = nil, output: TransitionEffectObservation) {
        self.owner = owner
        self.callerCopy = callerCopy
        self.output = output
    }
}

/// The generated holder's sends, in execution order. Only an active step has an
/// outbox. The model's field walk never observes it and publication takes it out.
@_documentation(visibility: internal)
public struct _MemberRequests: Sendable {
    private(set) var items: [_AuthoredRequest] = []
    private(set) var failure: (any Error)?
    let accepting: Bool

    public var count: Int { items.count }

    /// The member's requests precede the parent's synchronous handling of its outputs.
    public mutating func take(_ child: inout _MemberRequests?, from role: Int) {
        guard let batch = child else { return }
        child = nil
        if failure == nil { failure = batch.failure }
        for item in batch.items {
            let path = [role] + item.owner
            items.append(.init(owner: path[...], callerCopy: item.callerCopy, output: item.output))
        }
    }

    public var child: Self { .init(accepting: accepting) }

    mutating func append(_ output: TransitionEffectObservation, callerCopy: Int? = nil) {
        items.append(.init(callerCopy: callerCopy, output: output))
    }

    mutating func fail(_ error: any Error) {
        if failure == nil { failure = error }
    }
}

/// A leaf has no doors or synchronous handlers. Only holders store the
/// ordered requests of a candidate alongside their ordinary typed outputs.
@_documentation(visibility: internal)
public protocol _MemberSender {
    var _swiftTLARequests: _MemberRequests? { get set }
}

extension _MemberSender {
    public var _swiftTLARequests: _MemberRequests? {
        get { nil }
        set { precondition(newValue?.items.isEmpty != false && newValue?.failure == nil) }
    }
}

/// A modifying accessor cannot throw. Carry the first handler error back to
/// the enclosing attempted step, where a refusal discards that branch.
@_documentation(visibility: internal)
public func _failOwnedOutputs(_ error: any Error, in requests: inout _MemberRequests?) {
    guard requests != nil else { preconditionFailure("Send the action to the machine: \(error)") }
    requests!.fail(error)
}

/// Append the request at the original call site, after evaluating its arguments.
@_documentation(visibility: internal)
public func _recordAuthoredEffect(_ request: TransitionEffectObservation, callerCopy: Int? = nil,
                                  in requests: inout _MemberRequests?) {
    guard requests != nil else { preconditionFailure("Send the action to the machine.") }
    requests!.append(request, callerCopy: callerCopy)
}

/// `_forEachAuthoredSuccessor` for a model with outputs: `visit` also gets what the run said, which `said` takes from
/// the leaf after its assertion checks.
/// Not inlined: Swift 6.4.2's StackNesting::fixNesting crashes on ClaimInspection._visitSuccessors when this is
/// inlined into it.
@_documentation(visibility: internal)
@inline(never)
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, sites: [AuthoredBranchLocation]? = [], resuming cursor: _AuthoredCursor? = nil,
    _ body: (inout Model, ChoiceScript, _AuthoredAssertions?) throws -> Void,
    said: (inout Model) -> [TransitionEffectObservation], effects visit: (Model, [TransitionEffectObservation], ChoiceScript) throws -> Void
) throws {
    try _forEachAuthoredSuccessor(of: model, sites: sites, resuming: cursor, body) { next, choices in
        var next = next
        let outputs = said(&next)
        try visit(next, outputs, choices)
    }
}

/// `_forEachAuthoredSuccessor` that gives `visit` each request of the run with the model that made it. What the model
/// itself said belongs to its own role.
func _forEachAuthoredSuccessor<Model: _MemberSender>(
    of model: Model, events: SystemBoxVisitor, continuing sender: ChoiceScript? = nil,
    receiving: ReceiverDemand? = nil, resuming cursor: _AuthoredCursor? = nil,
    _ body: (inout Model, ChoiceScript, _AuthoredAssertions?) throws -> Void, said: (inout Model) -> [TransitionEffectObservation],
    requests visit: (Model, [_AuthoredRequest], ChoiceScript, [HandlerInvocation]?) throws -> Void
) throws {
    let accepting: Bool
    if case .acceptance? = receiving { accepting = true } else { accepting = false }
    let log = _AuthoredCursor.assertions(for: cursor, sites: [], effects: !accepting)
    var handlers: [HandlerInvocation]?
    try forEachSuccessor(of: model, continuing: sender, resuming: cursor, { next, choices in
        next._swiftTLARequests = .init(accepting: accepting)
        // An accessor reports a failure when it returns. A direct send throws
        // at the call site. Both reject exactly the current choice.
        do {
            if let log {
                handlers = try _checkingAssertions(log, resuming: cursor) { try body(&next, choices, $0) }
            } else {
                try body(&next, choices, nil)
            }
            if let failure = next._swiftTLARequests?.failure { throw failure }
        } catch let refusal as Refusal {
            if let count = refusal.rejectedDemand {
                guard count < LinkSlots.uncountable else { throw ModelCompositionError.exceededQueueBound }
                try events(.capacityRejected(choices))
            }
            throw refusal
        }
    }, { next, choices in
        var next = next
        var requests = next._swiftTLARequests?.items ?? []
        next._swiftTLARequests = nil
        for output in said(&next) { requests.append(.init(output: output)) }
        try visit(next, requests, choices, handlers)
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

/// One checked attempt owns its first failed assertion and the ordered outputs
/// consumed by its handlers. Live application calls have no such record.
@_documentation(visibility: internal)
public final class _AuthoredAssertions: Sendable {
    private struct Attempt: Sendable {
        var first: Result<AssertionPlace, NativeMachineEvaluationError>?
        var path: [String] = []
        var taken: [HandlerInvocation] = []
    }
    private let attempt = Locked(Attempt())
    /// The asserts the step's claims know, by where their calls are; nil when any assert of the step counts.
    let sites: [AuthoredBranchLocation]?

    private let effects: Bool

    @usableFromInline
    init(sites: [AuthoredBranchLocation]?, effects: Bool = false) {
        self.sites = sites
        self.effects = effects
    }

    /// Whether the assert in `file` (its `#fileID`) at `line` and `column` has a claim of its own.
    func knows(file: String, line: UInt, column: UInt) -> Bool {
        sites.map { $0.contains { $0.locates(file: file, line: line, column: column) } } ?? true
    }

    struct AssertionPlace: Sendable {
        let owner: ObjectIdentifier?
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

    func record(_ result: Result<AssertionPlace, NativeMachineEvaluationError>) {
        attempt.withLock {
            if $0.first == nil { $0.first = result }
        }
    }

    /// A nested probe has already classified its assertion against the probed
    /// operation's sites. Keep its failure intact, even if the caller refused.
    func take() throws -> (failure: AssertionPlace?, handlers: [HandlerInvocation]?) {
        try attempt.withLock { state in
            defer { state = Attempt() }
            return try (state.first?.get(), effects ? state.taken : nil)
        }
    }

    /// The caller resumes its own path before it consumes the child's outputs.
    public func enterOwned(_ role: String) {
        guard effects else { return }
        attempt.withLock { $0.path.append(role) }
    }

    public func leaveOwned() {
        guard effects else { return }
        attempt.withLock { _ = $0.path.removeLast() }
    }

    public func consumed<Binding: _OutputBinding>(
        _ output: Binding.Output, of _: Binding, from role: String, handler: String,
        location: @autoclosure () -> AuthoredBranchLocation?, copy: @autoclosure () -> String? = nil
    ) {
        guard effects else { return }
        consumed(Binding._observation(output), from: role, handler: handler, location: location(), copy: copy())
    }

    func consumed(_ value: @autoclosure () -> TransitionEffectObservation, from role: @autoclosure () -> String, handler: String,
                  location: AuthoredBranchLocation?, copy: @autoclosure () -> String? = nil) {
        guard effects else { return }
        let output = value()
        let sender = role() + (copy().map { "[" + $0 + "]" } ?? "")
        attempt.withLock { state in
            state.taken.append(.init(owner: state.path.joined(separator: "."), sender: sender,
                                     method: handler, location: location, output: output))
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
        if !condition() { _authoredAssertionFailed(message(), owner: Self.self, file: file, line: line, column: column, assertions: nil) }
    }

    /// `assert` in a static method of a model, as in an instance method.
    @_transparent
    public static func assert(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = String(),
                              file: StaticString = #fileID, line: UInt = #line, column: UInt = #column) {
        if !condition() { _authoredAssertionFailed(message(), owner: Self.self, file: file, line: line, column: column, assertions: nil) }
    }
}

/// A false `assert` in a model. While the checker runs a step, it is recorded and written out the first time, before
/// the step runs on: a line after it that stops the program then still has the assert named before it. The way through
/// the step has no successor; a claim of the step reports an assert it knows, and the checker reports any other as a
/// failure of the step at its line. Outside the checker's steps, as in an app, it stops the program at the author's line.
@_documentation(visibility: internal)
@inline(never)
public func _authoredAssertionFailed(_ message: String, owner: Any.Type? = nil, file: StaticString, line: UInt, column: UInt, assertions: _AuthoredAssertions?) {
    let text = message.isEmpty ? "" : ": " + message
    guard let log = assertions else { preconditionFailure("assert failed\(text)", file: file, line: line) }
    let known = log.knows(file: "\(file)", line: line, column: column)
    log.record(.success(.init(owner: owner.map(ObjectIdentifier.init), file: "\(file)", line: line, column: column,
                              message: message, known: known)))
    let place = "\(file):\(line):\(column)"
    if _AuthoredAssertions.written.withLock({ $0.insert(place).inserted }) {
        FileHandle.standardError.write(Data("SwiftTLA: assert failed at \(place)\(text); this way through the step has no successor.\n".utf8))
    }
}

/// Runs `body`, one way through an author's step, under `log`, the record of its asserts. A false `assert` on the way
/// leaves it without a successor, as the TLA+ action guards each path; the first one counts, since the program stops
/// there. One a claim knows is the claim's to report. Any other fails the step at its line.
@usableFromInline
@discardableResult
func _checkingAssertions(_ log: _AuthoredAssertions, resuming cursor: _AuthoredCursor? = nil,
                         _ body: (_AuthoredAssertions) throws -> Void) throws -> [HandlerInvocation]? {
    var thrown: (any Error)?
    do { try body(log) } catch { thrown = error }
    let evidence = try log.take()
    if let first = evidence.failure {
        guard first.known else { throw first.failure }
        try cursor?.rejected(first)
        throw Refusal(reason: "An assert on this path fails")
    }
    if let thrown { throw thrown }
    return evidence.handlers
}

/// An owned turn nested inside a linked member still belongs to the calling
/// operation. Only checked turns record their first failed assertion.
func _firstFailedAssert(resuming cursor: _AuthoredCursor?,
                        _ body: (_AuthoredAssertions?) throws -> Bool
) throws -> (Bool, _AuthoredAssertions.AssertionPlace?, [HandlerInvocation]?) {
    guard let log = _AuthoredCursor.assertions(for: cursor, sites: [], effects: true) else { return (try body(nil), nil, nil) }
    let result: Bool
    do { result = try body(log) } catch {
        // The failed assertion preceded this error. Keep its original site.
        if let first = try log.take().failure { return (false, first, nil) }
        throw error
    }
    let evidence = try log.take()
    return (result, evidence.failure, evidence.handlers)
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
    static func _caseIndex(_ output: Output) -> Int
    static func _observation(_ output: Output) -> TransitionEffectObservation
}

/// A handler arm bound to one case of its output declaration.
/// Only the route ledger needs the spelling. Delivery uses declaration indices.
@_documentation(visibility: internal)
public struct _OutputCase<Output>: Sendable {
    let name: String
    let index: Int

    public init(_ name: String, index: Int) {
        self.name = name
        self.index = index
    }
}
