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
        // A new script starts at the first run: no choices yet.
        var running = true
        while running {
            var copy = state
            do {
                try body(&copy)
            } catch is Refused {
                running = script.advance()
                continue
            }
            try visit(copy)
            running = script.advance()
        }
    }
}

/// Runs `body` with every choice at its first value. A generated machine loads a state into the author's struct this
/// way when a stored property starts at `#anyOf`: Swift takes that start in every initializer, and the loading one
/// replaces it at once.
@inlinable
func withFirstChoices<Output>(_ body: () throws -> Output) rethrows -> Output {
    // A load keeps the choices of its own `#anyOf` starts. Its draws and printed values stay with the step it runs in.
    let script = ChoiceScript(loadingIn: ChoiceScript.current)
    return try ChoiceScript.$current.withValue(script, operation: body)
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
    if let order = formalValueOrder(of: Domain.Element.self) { members.sort(by: order) }
    return members
}
