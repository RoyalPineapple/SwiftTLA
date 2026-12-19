/// The choices of one run of one action: the index each `#oneOf` takes, in the order the action asks.
///
/// A run follows the script and takes index zero once the script ends. `next` then gives the script of the next
/// run in odometer order, so repeated runs take every combination of choices exactly once.
@usableFromInline
final class ChoiceScript: Sendable {
    @usableFromInline
    struct Run: Sendable {
        @usableFromInline var script: [Int] = []
        @usableFromInline var taken: [Int] = []
        @usableFromInline var sizes: [Int] = []
        /// For each choice among values without an order of their own, the order this step gave them.
        @usableFromInline var orders: [(any _AnyChoiceOrder)?] = []

        @usableFromInline
        init() {}
    }

    @usableFromInline let run = Locked(Run())

    /// The script of the action that the current task is running, if a check or a machine is running one.
    @TaskLocal @usableFromInline static var current: ChoiceScript?

    @usableFromInline
    init() {}

    @inlinable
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
    @inlinable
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
            while $0.orders.count <= position { $0.orders.append(nil) }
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
            return position < $0.orders.count ? $0.orders[position] : nil
        }
        return (known as? _ChoiceOrder<Element>)?.values
    }

    /// The next choice from an order that `knownOrder` gave.
    @inlinable
    func choose<Element>(fromKnown order: [Element]) throws -> Element {
        order[try choose(among: order.count)]
    }

    /// The script after the last run in odometer order, or `nil` when every combination has run.
    @inlinable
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
