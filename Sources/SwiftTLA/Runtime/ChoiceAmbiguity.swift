// A hook a running `#choose` calls. Only a check sets it (a search with value swaps); a running app never does, so
// the step pays one task-local read.

/// Whether a `#choose` had more than one value to pick from while a search with swaps ran. Its pick follows the order
/// of the values, which a swap changes, so such a search cannot stand and the check searches again without swaps.
package enum ChoiceAmbiguity {
    @TaskLocal static var recorder: Locked<Bool>?

    /// Runs `body`, and says whether a `#choose` in it met two values that pass its test.
    package static func watching<Result>(_ body: () throws -> Result) rethrows -> (result: Result, ambiguous: Bool) {
        let recorder = Locked(false)
        let result = try $recorder.withValue(recorder) { try body() }
        return (result, recorder.withLock { $0 })
    }

    /// Whether a search is watching, so `#choose` should count every value that passes.
    static var isWatching: Bool { recorder != nil }

    static func recordAmbiguous() {
        recorder?.withLock { $0 = true }
    }
}

/// Whether a search with swaps is watching `#choose`, for the author's `#choose`, which inlines into the model.
@usableFromInline func _choiceAmbiguityIsWatched() -> Bool { ChoiceAmbiguity.isWatching }

@usableFromInline func _recordAmbiguousChoice() { ChoiceAmbiguity.recordAmbiguous() }
