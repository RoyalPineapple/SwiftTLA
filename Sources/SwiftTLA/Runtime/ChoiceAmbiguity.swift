// A hook a running `#choose` calls. Only a check sets it (a search with value swaps); a running app never does, so
// the step pays one task-local read.

/// Whether a `#choose` had more than one value to pick from while a search with swaps ran. Its pick follows the order
/// of the values, which a swap changes, so such a search cannot stand and the check searches again without swaps.
@usableFromInline
package enum ChoiceAmbiguity {
    @TaskLocal static var recorder: Locked<Bool>?

    /// Runs `body`, and says whether a `#choose` in it met two values that pass its test.
    package static func watching<Result>(_ body: () throws -> Result) rethrows -> (result: Result, ambiguous: Bool) {
        let recorder = Locked(false)
        let result = try $recorder.withValue(recorder) { try body() }
        return (result, recorder.withLock { $0 })
    }

    @usableFromInline static var isWatching: Bool { recorder != nil }

    @usableFromInline static func recordAmbiguous() {
        recorder?.withLock { $0 = true }
    }
}
