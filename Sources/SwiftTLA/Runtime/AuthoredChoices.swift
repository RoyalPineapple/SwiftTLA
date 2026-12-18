/// Runs `body` on a copy of `state` once for each combination of its choices, and gives each state it leaves to
/// `visit`. A run that refuses gives none. `state` is never written.
///
/// A generated machine steps through this function, so the step it checks is the author's compiled method.
@inlinable
func forEachSuccessor<Model>(
    of state: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    let script = ChoiceScript()
    try ChoiceScript.$current.withValue(script) {
        var choices: [Int]? = []
        while let current = choices {
            script.start(current)
            var copy = state
            do {
                try body(&copy)
            } catch is Refused {
                choices = script.next
                continue
            }
            try visit(copy)
            choices = script.next
        }
    }
}

/// Runs `body` with every choice at its first value. A generated machine loads a state into the author's struct this
/// way when a stored property starts at `#anyOf`: Swift takes that start in every initializer, and the loading one
/// replaces it at once.
@inlinable
func withFirstChoices<Output>(_ body: () throws -> Output) rethrows -> Output {
    let script = ChoiceScript()
    script.start([])
    return try ChoiceScript.$current.withValue(script, operation: body)
}
