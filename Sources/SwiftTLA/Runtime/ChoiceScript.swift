/// The choices of one run of one action: the index each `#oneOf` takes, in the order the action asks.
///
/// A run follows the script and takes index zero once the script ends. `advance` then moves the script to the next
/// run in odometer order, so repeated runs take every combination of choices exactly once.
///
/// A script with a `picker` is an application's run of a step: each choice point takes its values in an order the
/// picker shuffles, so the first run that is not refused takes each value with the chance `randomElement()` gives it.
@usableFromInline
final class ChoiceScript: Sendable {
    enum RecordedAttempt { case waiting, running, delivered, invalid }

    @usableFromInline
    struct Run: Sendable {
        var attempt = RecordedAttempt.waiting
        var settling = false
        @usableFromInline var script: [Int] = []
        @usableFromInline var taken: [Int] = []
        var consumedStarts = 0
        @usableFromInline var sizes: [Int] = []
        /// For each choice among values without an order of their own, the order this step gave them.
        @usableFromInline var orders: [(any _AnyChoiceOrder)?] = []
        /// With a picker: for each choice point, the shuffled order in which it takes its values.
        @usableFromInline var shuffles: [[Int]] = []

        @usableFromInline
        init() {}

        /// Starts the run that `script` names.
        @inlinable
        mutating func begin() {
            // An order holds for as long as the choices before it stay the same: the same run then asks the same question.
            let retained = ChoiceScript.retainedOrders(orders: orders.count, scriptLength: script.count)
            orders.removeSubrange(retained...)
            // A shuffle, too, holds while the choices before it stay the same; the script's last choice moved on.
            shuffles.removeSubrange(min(script.count, shuffles.count)...)
            taken.removeAll(keepingCapacity: true)
            sizes.removeAll(keepingCapacity: true)
        }
    }

    @usableFromInline let run = Locked(Run())
    /// Present only on the short scope that transfers checked starts into Swift.
    /// A child's property defaults can run inside its holder's initializer.
    /// Even identical value types cannot spend another declaration's bindings.
    let starts: (owner: ObjectIdentifier, values: [_InitialBinding], members: (any Sendable)?)?

    func takeStart<Value>() -> Value {
        let index = run.withLock {
            let position = $0.consumedStarts
            $0.consumedStarts += 1
            return position
        }
        guard let values = starts?.values, values.indices.contains(index), let value = values[index].value as? Value else {
            preconditionFailure("An authored #anyOf did not match its checked binding")
        }
        return value
    }

    @usableFromInline let expectedSite: Int?
    @usableFromInline let expectedSizes: [Int]?
    @usableFromInline let expectedValues: [TLAValue]?

    @usableFromInline
    func beginRecordedAttempt() throws {
        try run.withLock {
            guard $0.attempt == .waiting else {
                $0.attempt = .invalid
                throw RecordedChoiceError.mismatch
            }
            $0.attempt = .running
        }
    }

    /// The sender only owns a prefix. Its enclosing network verifies the complete
    /// turn after synchronous outputs settle, before delivering any successor.
    func settlingOutputs() {
        run.withLock { $0.settling = true }
    }

    @usableFromInline
    func verifyRecordedAttempt(settled: Bool = false) throws {
        try run.withLock {
            if $0.settling && !settled { return }
            guard $0.attempt == .running, $0.taken == $0.script, $0.sizes == expectedSizes else {
                $0.attempt = .invalid
                throw RecordedChoiceError.mismatch
            }
            $0.attempt = .delivered
        }
    }

    @usableFromInline
    func invalidateRecordedAttempt() {
        run.withLock { $0.attempt = .invalid }
    }

    /// The shuffles of an application's run; nil for a check, which takes every combination.
    @usableFromInline let picker: ChoicePicker?
    /// Set for a run that may take only a step with one outcome (`_pickInPlace` without a picker): a choice among
    /// several values refuses the step, before its first write.
    @usableFromInline let single: Bool

    /// A strict run only retains the width of the choice it refused.
    @usableFromInline var ambiguous: Bool { single && run.withLock { !$0.sizes.isEmpty } }

    /// The script of the action that the current task is running, if a check or a machine is running one.
    @TaskLocal @usableFromInline static var current: ChoiceScript?

    @usableFromInline init(picker: ChoicePicker? = nil, single: Bool = false, expectedSizes: [Int]? = nil,
                           expectedValues: [TLAValue]? = nil, expectedSite: Int? = nil,
                           starts: (owner: ObjectIdentifier, values: [_InitialBinding], members: (any Sendable)?)? = nil) {
        self.starts = starts
        self.expectedValues = expectedValues
        self.expectedSite = expectedSite
        self.expectedSizes = expectedSizes
        self.picker = picker
        self.single = single
    }

    @inlinable
    func start(_ script: [Int]) {
        run.withLock {
            $0.script = script
            $0.begin()
        }
    }

    /// The index of the next choice among `count` values. A choice among no values refuses the action.
    @inlinable
    func choose(among count: Int, empty: StaticString = "A #oneOf has no value to choose") throws(Refusal) -> Int {
        guard Self.offersChoice(count: count) else { throw Refusal(reason: empty) }
        if single {
            if count == 1 { return 0 }
            run.withLock { $0.sizes.append(count) }
            throw Refusal(reason: "A step with several outcomes ran without a picker.")
        }
        let picker = picker
        let selectedIndex: Int? = run.withLock {
            let position = $0.taken.count
            if let expectedSizes, !expectedSizes.indices.contains(position) || expectedSizes[position] != count {
                return nil
            }
            let index = Self.choiceIndex(script: $0.script, position: position)
            precondition(index < count, "A scripted choice names a value that this run of the action does not offer.")
            $0.taken.append(index)
            $0.sizes.append(count)
            guard let picker else { return index }
            if position == $0.shuffles.count { $0.shuffles.append(picker.shuffled(count)) }
            precondition($0.shuffles[position].count == count, "A choice point offers another number of values.")
            return $0.shuffles[position][index]
        }
        guard let selectedIndex else {
            invalidateRecordedAttempt()
            throw Refusal(reason: "The recorded choice no longer matches this step.")
        }
        return selectedIndex
    }

    /// The next choice from `values`, which have no order of their own, such as the members of a `Set`.
    ///
    /// Two equal sets can list their members in different orders, and each run of a step builds its sets again. So the
    /// first run that asks keeps the order it saw, sorted by `areInIncreasingOrder` when the caller gives an order
    /// that equal sets share, and the later runs of the step take their member from that order (`knownOrder`).
    /// The script keeps the order across the runs, so the values must be `Sendable`.
    @inlinable
    func choose<Values: Collection>(
        from values: Values, by areInIncreasingOrder: ((Values.Element, Values.Element) -> Bool)? = nil,
        empty: StaticString = "A #oneOf has no value to choose"
    ) throws(Refusal) -> Values.Element where Values.Element: Sendable {
        var order = Array(values)
        if order.count > 1, let areInIncreasingOrder { order.sort(by: areInIncreasingOrder) }
        let index = try choose(among: order.count, empty: empty)
        if single { return order[index] }
        let kept = _ChoiceOrder(order)
        // The same index in a rebuilt collection can name a different value. Verify
        // before returning to the action, which may trap on a different arm.
        if let expectedValues {
            let position = run.withLock { $0.taken.count - 1 }
            guard expectedValues.indices.contains(position), kept.binding(at: index) == expectedValues[position] else {
                invalidateRecordedAttempt()
                throw Refusal(reason: "The recorded choice no longer names this value.")
            }
        }
        run.withLock {
            let position = $0.taken.count - 1
            let count = Self.rememberedOrders(orders: $0.orders.count, position: position)
            $0.orders.append(contentsOf: repeatElement(nil, count: count - $0.orders.count))
            $0.orders[position] = kept
        }
        return order[index]
    }

    /// The order an earlier run of the step kept for the choice that comes next, when the choices before it are the same.
    ///
    /// The same run then asks the same question, so the caller need not build the values again.
    @inlinable
    func knownOrder<Element: Sendable>(of _: Element.Type) -> [Element]? {
        let known = run.withLock {
            let position = $0.taken.count
            return Self.hasCachedOrder(orders: $0.orders.count, position: position) ? $0.orders[position] : nil
        }
        return (known as? _ChoiceOrder<Element>)?.values
    }

    /// The next choice from an order that `knownOrder` gave.
    @inlinable
    func choose<Element>(
        fromKnown order: [Element], empty: StaticString = "A #oneOf has no value to choose"
    ) throws(Refusal) -> Element {
        order[try choose(among: order.count, empty: empty)]
    }

    /// Starts the run after the last one in odometer order, as `start` does; false when every combination has run.
    ///
    /// The engine model `ChoiceEnumeration` decides the next script: what the last run took, with its last choice
    /// that has another value moved on and the choices after it dropped.
    @usableFromInline
    func advance(after prefix: Run? = nil) -> Bool {
        guard expectedSizes == nil else { return false }
        return run.withLock { run in
            guard ChoiceEnumeration.hasNext(taken: run.taken, sizes: run.sizes) else { return false }
            let next = ChoiceEnumeration.nextScript(taken: run.taken, sizes: run.sizes)
            // A carry into the sender belongs to its visitor, after this handler returns.
            if let prefix, next.count <= prefix.taken.count { return false }
            run.script = next
            run.begin()
            if let prefix {
                run.taken = prefix.taken
                run.sizes = prefix.sizes
            }
            return true
        }
    }

    /// Siblings see the original sender's choices. Receipt validation belongs to
    /// the complete turn and must survive the unwind, including a failed visit.
    @usableFromInline
    func restoreSender(_ prefix: Run) {
        run.withLock {
            let attempt = $0.attempt
            $0 = prefix
            $0.attempt = attempt
        }
    }

    /// The script offset and width of the start binding just accepted.
    var lastChoice: (index: Int, count: Int) {
        run.withLock { ($0.taken.last!, $0.sizes.last!) }
    }

    /// Starts this run again with the same choices. The orders it gave its choices so far still hold: the run asks
    /// the same questions in the same order.
    func replay() {
        run.withLock { run in
            run.taken.removeAll(keepingCapacity: true)
            run.sizes.removeAll(keepingCapacity: true)
        }
    }

    @usableFromInline static func retainedOrders(orders: Int, scriptLength: Int) -> Int {
        ChoiceEnumeration.retainedOrderCount(orders: orders, scriptLength: scriptLength)
    }

    @usableFromInline static func offersChoice(count: Int) -> Bool {
        ChoiceEnumeration.offersChoice(count: count)
    }

    @usableFromInline static func choiceIndex(script: [Int], position: Int) -> Int {
        ChoiceEnumeration.choiceIndex(script: script, position: position)
    }

    @usableFromInline static func rememberedOrders(orders: Int, position: Int) -> Int {
        ChoiceEnumeration.rememberedOrderCount(orders: orders, position: position)
    }

    @usableFromInline static func hasCachedOrder(orders: Int, position: Int) -> Bool {
        ChoiceEnumeration.hasCachedOrder(orders: orders, position: position)
    }

}

/// Where an application's run of a step gets its random choices: a SplitMix64 generator seeded from the generator the
/// application gave `send(_:using:)` or the actor, so the same seed takes the same steps.
@usableFromInline
final class ChoicePicker: Sendable {
    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private let generator: Locked<SplitMix64>
    /// A trial can decline an otherwise successful choice after its handlers
    /// settle. The enclosing operation ends the walk at its first legal move.
    @usableFromInline enum Selection: Equatable, Sendable { case none, immediate, trial }
    @usableFromInline let selection: Selection
    @usableFromInline var picks: Bool { selection != .none }

    /// The picker of the run an application is taking in the current task, if any.
    @TaskLocal @usableFromInline static var current: ChoicePicker?

    /// A scope whose steps never pick: the checker's own runs, and the engine models a check runs. A step with several
    /// outcomes there throws `GeneratedMachineError.ambiguousAction`, so a check gives the same report every time.
    @usableFromInline static let never = ChoicePicker(state: 0, selection: .none)

    convenience init(using source: inout some RandomNumberGenerator) {
        self.init(state: source.next(), selection: .immediate)
    }

    private init(state: UInt64, selection: Selection) {
        generator = Locked(SplitMix64(state: state))
        self.selection = selection
    }

    /// The picker a step in this scope takes its choices from: none in a check or under `never`.
    @usableFromInline static var picking: ChoicePicker? {
        guard let current, current.picks else { return nil }
        return current
    }

    /// One drive tries its turns serially. Reuse its private picker, resetting it
    /// from the committed stream before each try. A refusal publishes no draw.
    struct Attempts {
        private let live: ChoicePicker
        private let trial = ChoicePicker(state: 0, selection: .trial)

        init(_ picker: ChoicePicker) { live = picker }

        func take(_ body: () throws -> Bool) rethrows -> Bool {
            let start = live.generator.withLock { $0 }
            trial.generator.withLock { $0 = start }
            guard try _picking(with: trial, body) else { return false }
            let selected = trial.generator.withLock { $0 }
            live.generator.withLock { $0 = selected }
            return true
        }
    }

    /// The indices `0..<count` in a random order.
    @usableFromInline
    func shuffled(_ count: Int) -> [Int] {
        generator.withLock { Array(0..<count).shuffled(using: &$0) }
    }

    /// A random index below `count`.
    func index(below count: Int) -> Int {
        generator.withLock { .random(in: 0..<count, using: &$0) }
    }
}

/// Runs `body`, the public `step(_:)` of a generated machine or a system, so that a step with several outcomes takes one
/// at random, drawn from the system generator. In a scope that already says how to pick, such as `send(_:using:)` or
/// the checker's `never`, that scope's word holds.
@_documentation(visibility: internal)
public func _pickingChoices<Result>(_ body: () throws -> Result) rethrows -> Result {
    guard ChoicePicker.current == nil else { return try body() }
    var generator = SystemRandomNumberGenerator()
    return try ChoicePicker.$current.withValue(ChoicePicker(using: &generator), operation: body)
}

/// Runs `body`, the `step(_:using:)` of a generated machine or a system, with its picks drawn from `generator`.
@_documentation(visibility: internal)
public func _pickingChoices<Result>(using generator: inout some RandomNumberGenerator,
                                    _ body: () throws -> Result) rethrows -> Result {
    try ChoicePicker.$current.withValue(ChoicePicker(using: &generator), operation: body)
}

/// A public visitor or an application gateway can run its own model. Only
/// authored handlers participate in the sending operation's choices.
@_documentation(visibility: internal)
public func _withIndependentChoices<Result>(_ body: () throws -> Result) rethrows -> Result {
    guard ChoiceScript.current != nil || ChoicePicker.current != nil else { return try body() }
    return try ChoiceScript.$current.withValue(nil) {
        try ChoicePicker.$current.withValue(nil, operation: body)
    }
}

/// The default picker for a standalone authored step.
@usableFromInline
func _applicationPicker() -> ChoicePicker {
    var generator = SystemRandomNumberGenerator()
    return ChoicePicker(using: &generator)
}

/// Scope a candidate’s choices to its uncommitted picker.
@usableFromInline
func _picking<Result>(with picker: ChoicePicker, _ body: () throws -> Result) rethrows -> Result {
    try ChoicePicker.$current.withValue(picker, operation: body)
}

/// Runs `body` so that no step in it picks: a step with several outcomes throws `ambiguousAction`. The checker runs the
/// machines it drives this way.
func withoutPicking<Result>(_ body: () throws -> Result) rethrows -> Result {
    try ChoicePicker.$current.withValue(ChoicePicker.never, operation: body)
}

/// Materializes a product by applying the odometer's decisions. The consumer supplies the actual typed values.
/// A known cardinality also lets a singleton-width product of many dimensions end without scanning its entire script.
extension ChoiceEnumeration {
    static func forEachCombination(sizes: [Int], cardinality: Int? = nil, _ visit: ([Int]) throws -> Void) rethrows {
        guard hasCombination(sizes: sizes) else { return }
        var script: [Int] = []
        var emitted = 0
        while true {
            let taken = fullScript(script: script, dimensions: sizes.count)
            try visit(taken)
            emitted += 1
            if emitted == cardinality { return }
            script = nextScript(taken: taken, sizes: sizes)
            if script.isEmpty { return }
        }
    }
}

/// The values of one choice in the order a step gave them, with the values' own type.
@usableFromInline
protocol _AnyChoiceOrder: AnyObject, Sendable {
    func binding(at index: Int) -> TLAValue?
}

@usableFromInline
final class _ChoiceOrder<Element: Sendable>: _AnyChoiceOrder {
    @usableFromInline let values: [Element]

    @usableFromInline
    func binding(at index: Int) -> TLAValue? {
        guard values.indices.contains(index), let value = values[index] as? any TLAValueConvertible,
              value.sourceIssue == nil else { return nil }
        return value.tlaValue
    }

    @inlinable
    init(_ values: [Element]) { self.values = values }
}

/// The reasons the refused runs gave while one application step was being worked out. A check installs none, so
/// its runs only pay for reading the task local when a `#when` with a reason says no.
@usableFromInline
final class RefusalReasons: Sendable {
    @TaskLocal private static var current: RefusalReasons?
    private let given = Locked<Set<String>>([])

    private init() {}

    /// Keeps `reason` while reasons are being collected.
    @usableFromInline
    static func note(_ reason: StaticString) {
        current?.given.withLock { _ = $0.insert("\(reason)") }
    }

    /// An inside turn can refuse on every scheduling pass. Only an input
    /// collecting a diagnostic needs to open the error and read its reason.
    @usableFromInline
    static func noteIfCollecting(_ error: any Error) {
        if current != nil, let refusal = error as? Refusal { note(refusal.reason) }
    }

    /// Runs `body` and gives its result with every distinct reason a run inside it gave, sorted and joined by "; ".
    /// The runs of a `#oneOf` come in a random order in an application's run, so the first reason would vary.
    @usableFromInline
    static func collecting<Result>(_ body: () throws -> Result) rethrows -> (Result, reason: String) {
        let reasons = RefusalReasons()
        let result = try $current.withValue(reasons, operation: body)
        let given = reasons.given.withLock { $0.sorted() }
        return (result, given.isEmpty ? unexplained : given.joined(separator: "; "))
    }

    /// The reason when no run gave one.
    static let unexplained = "No step of this action can be taken in this state"
}

/// Notes why a generated machine found no step: a sent argument outside its `@In` values.
@_documentation(visibility: internal)
public func _noteRefusal(_ reason: StaticString) {
    RefusalReasons.note(reason)
}
