/// Runs `body` on a copy of `state` once for each combination of its choices, and gives each state it leaves to
/// `visit`. A run that refuses gives none. `state` is never written.
///
/// In an application's run (`ChoicePicker.current`), each `#oneOf` takes its values in a shuffled order and only the
/// first run that is not refused is given to `visit`: a random pick of the values the check tried, with a refused
/// pick skipped. A check installs no picker and takes every combination.
///
/// A generated machine steps through this function, so the step it checks is the author's compiled method.
@inlinable
func forEachSuccessor<Model>(
    of state: Model, continuingOutput: Bool = false,
    _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    let sender = continuingOutput ? ChoiceScript.current : nil
    let prefix = sender?.run.withLock { $0 }
    defer { if let prefix { sender?.restoreSender(prefix) } }
    let picker = ChoicePicker.picking
    // A nested enabledness probe has its own choices, outside the recorded outer action.
    let selected = picker == nil && ChoiceScript.current == nil ? ChoiceScript.selected : nil
    try selected?.beginRecordedAttempt()
    let script = sender ?? selected ?? ChoiceScript(picker: picker)
    try ChoiceScript.$current.withValue(script) {
        // A new script starts at the first run: no choices yet.
        var running = true
        while running {
            var copy = state
            do {
                if picker == nil {
                    try body(&copy)
                } else {
                    // A step the author's method takes inside this one, such as a member's, is not the application's.
                    try ChoicePicker.$current.withValue(ChoicePicker.never) { try body(&copy) }
                }
            } catch let refusal as Refusal {
                RefusalReasons.note(refusal.reason)
                running = script.advance(after: prefix)
                continue
            }
            try selected?.verifyRecordedAttempt()
            try visit(copy)
            running = picker == nil && script.advance(after: prefix)
        }
    }
}

/// The values of an action parameter's `@In(values)` domain, as the machine offers them: each value once, in TLA+'s
/// order of formal values, the order `#oneOf` and `#choose` use. The domain is the author's own expression, evaluated
/// on the struct the machine loads the state into. Two equal `Set`s can list their members in different orders, so
/// the order of the collection is never used. An element that is no formal value keeps the collection's order.
///
/// The successors of an action follow this order, and a sent argument is a member exactly when it is `contains`ed here.
@_documentation(visibility: internal)
@inlinable
public func _authoredDomain<Domain: Sequence>(_ domain: Domain) -> [Domain.Element] where Domain.Element: Hashable {
    var members = Array(domain)
    guard members.count > 1 else { return members }
    var seen = Set<Domain.Element>(minimumCapacity: members.count)
    members.removeAll { !seen.insert($0).inserted }
    knownFormalValueOrder(of: Domain.Element.self).sort(&members)
    return members
}

/// Runs `step`, an author's method that makes a choice, on the author's struct in place, as a running model takes it:
/// each `#oneOf` takes its values in a random order, and a run that is refused is followed by a run with the next
/// value, as `forEachSuccessor` does on copies. A refused run wrote nothing, because the compiler sends a step here
/// only when every choice and every refusal comes before its first write. When every run is refused, the last refusal
/// is thrown.
///
/// Inside a run that already enumerates choices (a check, which tries every value: `forEachSuccessor`, `everyPick`; or
/// a holder's step that picks), `step` runs once, on that run's values. With neither a picker nor a script, in a run that
/// takes only steps with one outcome (`_ModelRun` without a picker), a choice among several values refuses `step`
/// before its first write and the run stops there (`ambiguousAction`). An isolated value has no enclosing
/// run, so it gets the same picker as an application. An explicit no-picking scope still wins.
@_documentation(visibility: internal)
@inlinable
public func _pickInPlace<Result>(when needed: Bool = true, _ step: () throws -> Result) throws -> Result {
    guard needed, ChoiceScript.current == nil else { return try step() }
    let standalone = ChoicePicker.current == nil && !_tracksAmbiguousPicks
    guard let picker = standalone ? _applicationPicker() : ChoicePicker.picking else {
        guard _tracksAmbiguousPicks else { return try step() }
        let script = ChoiceScript(single: true)
        do {
            return try ChoiceScript.$current.withValue(script) { try step() }
        } catch {
            if script.run.withLock({ $0.sizes.contains { $0 > 1 } }) { _noteAmbiguousPick() }
            throw error
        }
    }
    let script = ChoiceScript(picker: picker)
    return try ChoiceScript.$current.withValue(script) {
        // When every value is refused, the refusal said is the same whatever order the values were tried in.
        var first: Refusal?
        while true {
            do {
                // A step the author's method takes inside this one, such as a member's, is not the application's.
                return try ChoicePicker.$current.withValue(ChoicePicker.never) { try step() }
            } catch let refusal as Refusal {
                RefusalReasons.note(refusal.reason)
                if first.map({ refusal.description < $0.description }) ?? true { first = refusal }
                guard script.advance() else { throw first ?? refusal }
            }
        }
    }
}

/// A probe stops at the first successful binding. The order and lifetime of nested
/// choices are the same as in a full walk, independent of the application's picker.
func firstBinding(accepting attempt: () throws -> Bool) rethrows -> Bool {
    let script = ChoiceScript()
    return try ChoiceScript.$current.withValue(script) {
        try ChoicePicker.$current.withValue(ChoicePicker.never) {
            repeat {
                if try attempt() { return true }
            } while script.advance()
            return false
        }
    }
}

/// A check observes every occurrence, even equal outcomes of different choices.
func everyPick<Outcome>(_ run: () throws -> Outcome?) rethrows -> [Outcome] {
    var outcomes: [Outcome] = []
    _ = try firstBinding {
        if let outcome = try run() { outcomes.append(outcome) }
        return false
    }
    return outcomes
}

extension SystemMemberModel {
    /// Unknown members require an enclosing picker. A generated model supplies
    /// its own answer from its checked inputs and its concrete children.
    @_documentation(visibility: internal)
    public static var _inputCanChoose: Bool { true }
}

/// The physical choices from one attempt, including singleton choices and duplicate values.
package struct RecordedChoice: Codable, Equatable, Sendable {
    package let taken: [Int]
    package let sizes: [Int]

    package let inside: Int?
    package let values: [TLAValue]

    package init(taken: [Int], sizes: [Int], values: [TLAValue] = [], inside: Int? = nil) {
        self.inside = inside
        self.values = values
        self.taken = taken
        self.sizes = sizes
    }
}

package enum RecordedChoiceError: Error, Equatable {
    case mismatch
}

/// Capture this at the successful callback, before the next odometer advance.
package func recordedChoice(inside: Int? = nil) -> RecordedChoice? {
    guard let script = ChoiceScript.current, script.picker == nil else { return nil }
    let run = script.run.withLock { $0 }
    var values: [TLAValue] = []
    for (position, index) in run.taken.enumerated() {
        guard run.orders.indices.contains(position), let value = run.orders[position]?.binding(at: index) else { return nil }
        values.append(value)
    }
    return RecordedChoice(taken: run.taken, sizes: run.sizes, values: values, inside: inside)
}

/// Run one typed checker visit, refusing invalid evidence before delivering a successor.
package func withRecordedChoice<Result>(_ choice: RecordedChoice, _ body: () throws -> Result) throws -> Result {
    guard ChoiceScript.selected == nil, ChoicePicker.picking == nil,
          choice.taken.count == choice.sizes.count, choice.values.count == choice.taken.count,
          zip(choice.taken, choice.sizes).allSatisfy({ $0 >= 0 && $0 < $1 }) else {
        throw RecordedChoiceError.mismatch
    }
    let script = ChoiceScript(expectedSizes: choice.sizes, expectedValues: choice.values, expectedSite: choice.inside)
    script.start(choice.taken)
    let result = try ChoiceScript.$selected.withValue(script, operation: body)
    guard script.run.withLock({ $0.attempt == .delivered }) else { throw RecordedChoiceError.mismatch }
    return result
}

/// One checked offer. Only its selected Swift value crosses into the nonthrowing author initializer.
@_documentation(visibility: internal)
public struct _InitialBinding: Sendable {
    let value: any Sendable
    public init(_ value: some Sendable) { self.value = value }
}

/// Enumerate prefixes with the same odometer as a step. An empty offer ends this prefix
/// before Swift needs a value. A thrown domain error or a trap stops the entire enumeration.
@_documentation(visibility: internal)
public struct _InitialChoices {
    private let script = ChoiceScript()
    private let checking: Bool

    public init(checking: Bool) { self.checking = checking }

    public func begin() {
        if checking { CheckBreadcrumbs.current?.startingInitial() }
    }

    public func next<Value: Sendable>(_ domain: () throws -> [Value]) throws -> Value? {
        if let values = script.knownOrder(of: Value.self) {
            return try script.choose(fromKnown: values)
        }
        let values = try domain()
        guard !values.isEmpty else { return nil }
        return try script.choose(from: values)
    }

    public func binding<Value: Sendable, State>(_ value: Value, for _: KeyPath<State, Value>) -> _InitialBinding {
        let choice = script.lastChoice
        if checking { CheckBreadcrumbs.current?.startingChoice(choice.index, of: choice.count) }
        return _InitialBinding(value)
    }

    public func advance() -> Bool { script.advance() }
}

/// Supply the checked choices to the initial construction of this model only.
@_documentation(visibility: internal)
public func _withInitialBindings<Model>(
    _ bindings: [_InitialBinding], members: (any Sendable)? = nil, _ build: () -> Model
) -> Model {
    let script = ChoiceScript(starts: (ObjectIdentifier(Model.self), bindings, members))
    return ChoiceScript.$current.withValue(script) {
        let model = build()
        precondition(script.run.withLock { $0.consumedStarts } == bindings.count, "Missing #anyOf in model initializer")
        return model
    }
}

/// The same checked initializer scope carries a holder's statically typed member arguments.
/// A normal application initializer evaluates the original child construction.
@_documentation(visibility: internal)
public func _initialOwnedMembers<Owner, Members>(for owner: Owner.Type, as _: Members.Type) -> Members? {
    guard let starts = ChoiceScript.current?.starts, starts.owner == ObjectIdentifier(owner),
          let supplied = starts.members else { return nil }
    guard let members = supplied as? Members else { preconditionFailure("Mismatched owned start") }
    return members
}

@_documentation(visibility: internal)
public func _hasInitialBindings<Model>(_: Model.Type) -> Bool {
    ChoiceScript.current?.starts?.owner == ObjectIdentifier(Model.self)
}

@_documentation(visibility: internal)
public func _takeInitialBinding<Value>() -> Value {
    guard let script = ChoiceScript.current else { preconditionFailure("Missing initial bindings") }
    return script.takeStart()
}
