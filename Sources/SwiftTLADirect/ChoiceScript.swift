#if canImport(os)
import os
#else
import Synchronization
#endif

/// The choices of one run of one action: the index each `oneOf` takes, in the order the action asks.
///
/// A run follows the script and takes index zero once the script ends. `next` then gives the script of the next
/// run in odometer order, so repeated runs take every combination of choices exactly once.
@usableFromInline
package final class ChoiceScript: Sendable {
    private struct Run: Sendable {
        var script: [Int] = []
        var taken: [Int] = []
        var sizes: [Int] = []
    }

    #if canImport(os)
    private let run = OSAllocatedUnfairLock(initialState: Run())
    #else
    private let run = Mutex(Run())
    #endif

    /// The script of the action that the current task is running, if a check or a machine is running one.
    @TaskLocal @usableFromInline package static var current: ChoiceScript?

    @usableFromInline
    package init() {}

    @usableFromInline
    package func start(_ script: [Int]) {
        run.withLock {
            $0.script = script
            $0.taken.removeAll(keepingCapacity: true)
            $0.sizes.removeAll(keepingCapacity: true)
        }
    }

    /// The index of the next choice among `count` values. A choice among no values refuses the action.
    @usableFromInline
    package func choose(among count: Int) throws -> Int {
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

    /// The choices the last run took, in order.
    @usableFromInline
    package var taken: [Int] { run.withLock { $0.taken } }

    /// The script after the last run in odometer order, or `nil` when every combination has run.
    @usableFromInline
    package var next: [Int]? {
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
