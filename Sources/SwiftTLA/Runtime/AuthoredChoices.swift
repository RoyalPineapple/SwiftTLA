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

/// The values of an action parameter's `@In(values)` domain, as the machine offers them: each value once, in TLA+'s
/// order of formal values, the order `#oneOf` and `#choose` use. The domain is the author's own expression, evaluated
/// on the struct the machine loads the state into. Two equal `Set`s can list their members in different orders, so
/// the order of the collection is never used. An element that is no formal value keeps the collection's order.
///
/// The successors of an action follow this order, and a sent argument is a member exactly when it is `contains`ed here.
@_documentation(visibility: internal)
public func _authoredDomain<Domain: Sequence>(_ domain: Domain) -> [Domain.Element] where Domain.Element: Hashable {
    var seen = Set<Domain.Element>()
    let members = domain.filter { seen.insert($0).inserted }
    let keyed = members.compactMap { member in (member as? any TLAValueType).map { (member: member, value: $0.tlaValue) } }
    guard keyed.count == members.count else { return members }
    return keyed.sorted { $0.value < $1.value }.map(\.member)
}
