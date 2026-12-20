/// The choices of one run of one action: the index each `#oneOf` takes, in the order the action asks.
///
/// A run follows the script and takes index zero once the script ends. `advance` then moves the script to the next
/// run in odometer order, so repeated runs take every combination of choices exactly once.
///
/// The script of a step also keeps what `randomElement(from:)` and `printValue` remember across the step's runs (see
/// `runScope`), so one object and one task-local value serve both.
@usableFromInline
final class ChoiceScript: Sendable {
    @usableFromInline
    struct Run: Sendable {
        @usableFromInline var script: [Int] = []
        @usableFromInline var taken: [Int] = []
        @usableFromInline var sizes: [Int] = []
        /// For each choice among values without an order of their own, the order this step gave them.
        @usableFromInline var orders: [(any _AnyChoiceOrder)?] = []
        /// The position of the next `randomElement(from:)` or `printValue` call in this run.
        @usableFromInline var callPosition = 0
        /// The member each `randomElement(from:)` call drew in an earlier run of the step, by call position.
        var draws: [Int: any Sendable] = [:]
        /// The values each `printValue` call printed in an earlier run of the step.
        var printed: Set<PrintedValue> = []

        @usableFromInline
        init() {}

        /// Starts the run that `script` names.
        @inlinable
        mutating func begin() {
            // An order holds for as long as the choices before it stay the same: the same run then asks the same question.
            let retained = ChoiceScript.retainedOrders(orders: orders.count, scriptLength: script.count)
            orders.removeSubrange(retained...)
            taken.removeAll(keepingCapacity: true)
            sizes.removeAll(keepingCapacity: true)
            callPosition = 0
        }
    }

    /// One value a `printValue` call printed: the call's position in the run and the printed text.
    struct PrintedValue: Hashable, Sendable {
        let position: Int
        let text: String
    }

    @usableFromInline let run = Locked(Run())
    /// Whether this is the script of a step's runs, which keeps the step's draws and printed values.
    private let isStep: Bool
    /// For a script that only loads a state (`withFirstChoices`): the step script that was current when it started.
    private let enclosingStep: ChoiceScript?

    /// The script of the action that the current task is running, if a check or a machine is running one.
    @TaskLocal @usableFromInline static var current: ChoiceScript?

    /// The script of a step's runs.
    @usableFromInline
    init() {
        isStep = true
        enclosingStep = nil
    }

    /// The script of a load that runs inside `enclosing`, the script current when it starts. Its `#oneOf` and `#anyOf`
    /// choices are its own; `randomElement(from:)` and `printValue` keep using the enclosing step's memory.
    @usableFromInline
    init(loadingIn enclosing: ChoiceScript?) {
        isStep = false
        enclosingStep = enclosing?.runScope
    }

    /// The script that keeps what `randomElement(from:)` and `printValue` remember across the runs of one step: this
    /// script for a step's runs, the enclosing step's for a load, `nil` outside a step.
    ///
    /// A step runs the author's method again from the start for each combination of its `#oneOf` choices. The runs of
    /// one step are one evaluation of the action, so the same call must give the same random member in every run, and a
    /// value that an earlier run already printed is not printed again. Calls are told apart by their order in the run,
    /// as `#oneOf` choices are.
    var runScope: ChoiceScript? { isStep ? self : enclosingStep }

    @inlinable
    func start(_ script: [Int]) {
        run.withLock {
            $0.script = script
            $0.begin()
        }
    }

    /// The index of the next choice among `count` values. A choice among no values refuses the action.
    @inlinable
    func choose(among count: Int) throws -> Int {
        guard Self.offersChoice(count: count) else { throw Refused() }
        return run.withLock {
            let position = $0.taken.count
            let index = Self.choiceIndex(script: $0.script, position: position)
            precondition(index < count, "A scripted choice names a value that this run of the action does not offer.")
            $0.taken.append(index)
            $0.sizes.append(count)
            return index
        }
    }

    /// The next choice from `values`, which have no order of their own, such as the members of a `Set`.
    ///
    /// Two equal sets can list their members in different orders, and each run of a step builds its sets again. So the
    /// first run that asks keeps the order it saw, sorted by `areInIncreasingOrder` when the caller gives an order
    /// that equal sets share, and the later runs of the step take their member from that order (`knownOrder`).
    /// The script keeps the order across the runs, so the values must be `Sendable`.
    @inlinable
    func choose<Values: Collection>(
        from values: Values, by areInIncreasingOrder: ((Values.Element, Values.Element) -> Bool)? = nil
    ) throws -> Values.Element where Values.Element: Sendable {
        var order = Array(values)
        if order.count > 1, let areInIncreasingOrder { order.sort(by: areInIncreasingOrder) }
        let index = try choose(among: order.count)
        let kept = _ChoiceOrder(order)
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
    func choose<Element>(fromKnown order: [Element]) throws -> Element {
        order[try choose(among: order.count)]
    }

    /// Starts the run after the last one in odometer order, as `start` does; false when every combination has run.
    ///
    /// The engine model `ChoiceEnumeration` decides the next script: what the last run took, with its last choice
    /// that has another value moved on and the choices after it dropped.
    @usableFromInline
    func advance() -> Bool {
        run.withLock { run in
            guard ChoiceEnumeration.hasNext(taken: run.taken, sizes: run.sizes) else { return false }
            run.script = ChoiceEnumeration.nextScript(taken: run.taken, sizes: run.sizes)
            run.begin()
            return true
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

    /// The member this call drew in an earlier run of the step, or a new draw when there is none.
    /// A new draw is also taken when the earlier member is not in `domain`: an earlier `#oneOf` choice changed the set.
    func draw<Member: Sendable>(from domain: Set<Member>) -> Member {
        run.withLock { run in
            let position = run.callPosition
            run.callPosition += 1
            let earlier = run.draws[position] as? Member
            if ChoiceEnumeration.reusesDraw(hasDraw: earlier != nil, stillMember: earlier.map(domain.contains) ?? false),
               let earlier { return earlier }
            let member = anyMember(of: domain)
            run.draws[position] = member
            return member
        }
    }

    /// Whether this call prints `text`: false when an earlier run of the step printed the same text at the same call.
    func admits(printing text: String) -> Bool {
        run.withLock { run in
            let position = run.callPosition
            run.callPosition += 1
            return run.printed.insert(PrintedValue(position: position, text: text)).inserted
        }
    }
}

/// Materializes a product by applying the odometer's decisions. The consumer supplies the actual typed values.
/// A known cardinality also lets a singleton-width product of many dimensions end without scanning its entire script.
extension ChoiceEnumeration {
    static func forEachCombination(sizes: [Int], cardinality: Int? = nil, _ visit: ([Int]) -> Void) {
        guard hasCombination(sizes: sizes) else { return }
        var script: [Int] = []
        var emitted = 0
        while true {
            let taken = fullScript(script: script, dimensions: sizes.count)
            visit(taken)
            emitted += 1
            if emitted == cardinality { return }
            script = nextScript(taken: taken, sizes: sizes)
            if script.isEmpty { return }
        }
    }
}

/// The values of one choice in the order a step gave them, with the values' own type.
@usableFromInline
protocol _AnyChoiceOrder: AnyObject, Sendable {}

@usableFromInline
final class _ChoiceOrder<Element: Sendable>: _AnyChoiceOrder {
    @usableFromInline let values: [Element]

    @inlinable
    init(_ values: [Element]) { self.values = values }
}

/// The step is not enabled in this state: `#when` found its condition false, or `#oneOf` had no value to give.
/// The run stops and the state does not change.
@usableFromInline
struct Refused: Error, Sendable {
    @inlinable
    init() {}
}
