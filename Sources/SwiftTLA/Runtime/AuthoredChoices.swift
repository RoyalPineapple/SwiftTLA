/// Runs `body` on a copy of `state` once for each combination of its choices, and gives each state it leaves to
/// `visit`. A run that refuses gives none. `state` is never written.
///
/// In an application's run, each `#oneOf` takes its values in a shuffled order and only the
/// first run that is not refused is given to `visit`: a random pick of the values the check tried, with a refused
/// pick skipped. A check installs no picker and takes every combination.
///
/// A generated machine steps through this function, so the step it checks is the author's compiled method.
@inlinable
func forEachSuccessor<Model>(
    of state: Model, continuing sender: ChoiceScript? = nil, resuming cursor: _AuthoredCursor? = nil,
    _ body: (inout Model, ChoiceScript) throws -> Void, _ visit: (Model, ChoiceScript) throws -> Void
) throws {
    let prefix = sender?.run.withLock { $0 }
    defer { if let prefix { sender?.restoreSender(prefix) } }
    let picker = cursor?.picker
    // Only the operation receiving the cursor starts the attempt. A handler
    // continues its sender, and an enabledness probe has a fresh script.
    let replay = cursor?.replay
    try replay?.beginRecordedAttempt()
    let script = cursor?.script ?? sender ?? ChoiceScript(picker: picker, single: cursor?.requiresUniqueChoice == true, refusals: cursor?.refusals)
    // A new script starts at the first run: no choices yet.
    var running = true
    while running {
        var copy = state
        do {
            try body(&copy, script)
        } catch let refusal as Refusal {
            if script.ambiguous { throw GeneratedMachineError.ambiguousAction }
            script.refusals?.record(refusal.reason)
            running = script.advance(after: prefix)
            continue
        }
        if script.ambiguous { throw GeneratedMachineError.ambiguousAction }
        try replay?.verifyRecordedAttempt()
        try visit(copy, script)
        running = picker?.selection != .immediate && script.advance(after: prefix)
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
/// An enclosing attempt owns its own script and retries. Only a standalone
/// step starts a new random selection here.
@_documentation(visibility: internal)
@inlinable
public func _pickInPlace<Result>(choices: ChoiceScript?, when needed: Bool = true, _ step: (ChoiceScript?) throws -> Result) throws -> Result {
    guard needed, choices == nil else { return try step(choices) }
    let script = ChoiceScript(picker: _applicationPicker())
    // When every value is refused, the refusal said is the same whatever order the values were tried in.
    var first: Refusal?
    while true {
        do {
            return try step(script)
        } catch let refusal as Refusal {
            if first.map({ refusal.description < $0.description }) ?? true { first = refusal }
            guard script.advance() else { throw first ?? refusal }
        }
    }
}

/// Take the first accepted combination of this binding. An application
/// supplies its trial picker. Observation always visits in declaration order.
func firstBinding(picking picker: ChoicePicker? = nil, refusals: RefusalReasons? = nil,
                  accepting attempt: (ChoiceScript) throws -> Bool) rethrows -> Bool {
    let script = ChoiceScript(picker: picker, refusals: refusals)
    repeat {
        if try attempt(script) { return true }
    } while script.advance()
    return false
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

extension ChoiceScript {
    package func recorded(inside: Int? = nil) -> RecordedChoice? {
        guard picker == nil, !single else { return nil }
        let run = self.run.withLock { $0 }
        var values: [TLAValue] = []
        for (position, index) in run.taken.enumerated() {
            guard run.orders.indices.contains(position), let value = run.orders[position]?.binding(at: index) else { return nil }
            values.append(value)
        }
        return RecordedChoice(taken: run.taken, sizes: run.sizes, values: values, inside: inside)
    }
}

/// Run one typed checker visit, refusing invalid evidence before delivering a successor.
package func withRecordedChoice<Result>(_ choice: RecordedChoice, _ body: (_AuthoredCursor) throws -> Result) throws -> Result {
    guard choice.taken.count == choice.sizes.count, choice.values.count == choice.taken.count,
          zip(choice.taken, choice.sizes).allSatisfy({ $0 >= 0 && $0 < $1 }) else {
        throw RecordedChoiceError.mismatch
    }
    let script = ChoiceScript(expectedSizes: choice.sizes, expectedValues: choice.values, expectedSite: choice.inside)
    script.start(choice.taken)
    let result = try body(_AuthoredCursor(script: script))
    guard script.run.withLock({ $0.attempt == .delivered }) else { throw RecordedChoiceError.mismatch }
    return result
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

    public func advance() -> Bool { script.advance() }
}

/// A start's `#anyOf` found no value to begin with: an empty offer, or a selected value that is not one of the values.
/// The checker goes on with its next choices; a selected start is not a start of the model.
@_documentation(visibility: internal)
public struct _NoInitialValue: Error, Equatable, Sendable {
    public init() {}
}

extension _InitialChoices {
    /// The value a start's `#anyOf` takes: the selected one when it is one of `values`, else the next the checker
    /// chooses from `values`. Without choices and a selection the start was not built by the checker, and `#anyOf`
    /// traps as it does in a public start.
    fileprivate static func value<Value: Sendable & Hashable>(
        _ values: () throws -> [Value], contains: (Value) throws -> Bool, start: _InitialChoices?, selected: Value?
    ) throws -> Value {
        if let selected {
            guard try contains(selected) else { throw _NoInitialValue() }
            guard let start else { return selected }
            guard let value = try start.next({ [selected] }) else { throw _NoInitialValue() }
            return start.recorded(value)
        }
        guard let start else {
            preconditionFailure("#anyOf needs a selected starting value. Use init(using:) or supply the initial state.")
        }
        guard let value = try start.next(values) else { throw _NoInitialValue() }
        return start.recorded(value)
    }

    fileprivate func recorded<Value>(_ value: Value) -> Value {
        if checking, let recorder = CheckBreadcrumbs.current {
            let choice = script.lastChoice
            recorder.startingChoice(choice.index, of: choice.count)
        }
        return value
    }
}

/// `#anyOf(values)` in a start, over a written list: its values in the order written, each once.
///
/// A start runs once for each combination of its choices, and a later run takes this choice's values from the order
/// the first run kept (`ChoiceScript.knownOrder`). So `elements` is built only when that order is not known yet.
@_documentation(visibility: internal)
public func _anyOf<Element: Hashable & Sendable>(
    _ elements: @autoclosure () throws -> [Element], start: _InitialChoices?, selected: Element?
) throws -> Element {
    try _InitialChoices.value({ _initialMembers(try elements()) }, contains: { try elements().contains($0) },
                              start: start, selected: selected)
}

/// `#anyOf(values)` in a start, over any other collection: its values in the order of their formal values, built and
/// sorted only when no earlier run of the start kept their order.
@_documentation(visibility: internal)
public func _anyOf<Elements: Sequence>(
    _ elements: @autoclosure () throws -> Elements, start: _InitialChoices?, selected: Elements.Element?
) throws -> Elements.Element where Elements.Element: Hashable & Sendable {
    try _InitialChoices.value({ _authoredDomain(try elements()) }, contains: { try elements().contains($0) },
                              start: start, selected: selected)
}

/// `#anyOf(Array.all(of: alphabet))` in a start: a supplied sequence over the alphabet. The checker cannot list
/// every such sequence.
@_documentation(visibility: internal)
public func _anyOf<Element: Hashable & Sendable>(
    _ domain: Array<Element>.UnboundedDomain, start: _InitialChoices?, selected: [Element]?
) throws -> [Element] {
    guard selected != nil || start == nil else { throw NativeMachineEvaluationError.nonEnumerableSequenceDomain }
    return try _InitialChoices.value({ [] }, contains: domain.contains, start: start, selected: selected)
}
