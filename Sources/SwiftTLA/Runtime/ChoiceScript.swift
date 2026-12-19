/// The choices of one run of one action: the index each `#oneOf` takes, in the order the action asks.
///
/// A run follows the script and takes index zero once the script ends. `next` then gives the script of the next
/// run in odometer order, so repeated runs take every combination of choices exactly once.
@usableFromInline
final class ChoiceScript: Sendable {
    private struct Run: Sendable {
        var script: [Int] = []
        var taken: [Int] = []
        var sizes: [Int] = []
        /// For each choice among values without an order of their own, the order this step gave them.
        var orders: [Order?] = []
    }

    /// The values of one choice, as an array of the values' own type.
    private struct Order: Sendable {
        let values: any Sendable
    }

    private let run = Locked(Run())

    /// The script of the action that the current task is running, if a check or a machine is running one.
    @TaskLocal @usableFromInline static var current: ChoiceScript?

    @usableFromInline
    init() {}

    @usableFromInline
    func start(_ script: [Int]) {
        run.withLock {
            $0.script = script
            // An order holds for as long as the choices before it stay the same: the same run then asks the same question.
            if $0.orders.count > script.count { $0.orders.removeSubrange(script.count...) }
            $0.taken.removeAll(keepingCapacity: true)
            $0.sizes.removeAll(keepingCapacity: true)
        }
    }

    /// The index of the next choice among `count` values. A choice among no values refuses the action.
    @usableFromInline
    func choose(among count: Int) throws -> Int {
        guard count > 0 else { throw Refused() }
        return run.withLock {
            let position = $0.taken.count
            let index = position < $0.script.count ? $0.script[position] : 0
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
    /// that equal sets share, and the later runs of the step take their member from that order. The script keeps the
    /// order across the runs, so the values must be `Sendable`.
    @usableFromInline
    func choose<Values: Collection>(
        from values: Values, by areInIncreasingOrder: ((Values.Element, Values.Element) -> Bool)? = nil
    ) throws -> Values.Element where Values.Element: Sendable {
        let count = values.count
        let index = try choose(among: count)
        let position = run.withLock { $0.taken.count - 1 }
        if let known = run.withLock({ position < $0.orders.count ? $0.orders[position] : nil }) {
            guard let order = known.values as? [Values.Element], order.count == count else {
                preconditionFailure("A run of the action asks for a different choice than the run before it with the same choices.")
            }
            return order[index]
        }
        var order = Array(values)
        if let areInIncreasingOrder { order.sort(by: areInIncreasingOrder) }
        let kept = Order(values: order)
        run.withLock {
            while $0.orders.count <= position { $0.orders.append(nil) }
            $0.orders[position] = kept
        }
        return order[index]
    }

    /// The order an earlier run of the step kept for the choice that comes next, when the choices before it are the same.
    ///
    /// The same run then asks the same question, so the caller need not build the values again.
    @usableFromInline
    func knownOrder<Element: Sendable>(of _: Element.Type) -> [Element]? {
        run.withLock {
            let position = $0.taken.count
            guard position < $0.orders.count, let known = $0.orders[position] else { return nil }
            return known.values as? [Element]
        }
    }

    /// The next choice from an order that `knownOrder` gave.
    @usableFromInline
    func choose<Element>(fromKnown order: [Element]) throws -> Element {
        order[try choose(among: order.count)]
    }

    /// The script after the last run in odometer order, or `nil` when every combination has run.
    @usableFromInline
    var next: [Int]? {
        run.withLock {
            var script = $0.taken
            while let last = script.last {
                if last + 1 < $0.sizes[script.count - 1] {
                    script[script.count - 1] = last + 1
                    return script
                }
                script.removeLast()
            }
            return nil
        }
    }
}

/// The step is not enabled in this state: `#when` found its condition false, or `#oneOf` had no value to give.
/// The run stops and the state does not change.
@usableFromInline
struct Refused: Error, Sendable {
    @inlinable
    init() {}
}
