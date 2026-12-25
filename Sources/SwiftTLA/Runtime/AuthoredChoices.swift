/// Runs `body` on a copy of `state` once for each combination of its choices, and gives each state it leaves to
/// `visit`. A run that refuses gives none. `state` is never written.
///
/// In an application's run (`ChoicePicker.current`), each `#oneOf` takes its values in a shuffled order and only the
/// first run that is not refused is given to `visit`: a random pick of the values the check tried, with a refused
/// pick skipped. A check installs no picker and takes every combination.
///
/// A generated machine steps through this function, so the step it checks is the author's compiled method.
@inlinable
func forEachSuccessor<Model>(
    of state: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    let picker = ChoicePicker.picking
    let script = ChoiceScript(picker: picker)
    try ChoiceScript.$current.withValue(script) {
        // A new script starts at the first run: no choices yet.
        var running = true
        while running {
            var copy = state
            do {
                if picker == nil {
                    try body(&copy)
                } else {
                    // A step the author's method takes inside this one, such as a member's, is not the application's.
                    try ChoicePicker.$current.withValue(ChoicePicker.never) { try body(&copy) }
                }
            } catch let refusal as Refused {
                RefusalReasons.note(refusal.reason)
                running = script.advance()
                continue
            }
            try visit(copy)
            running = picker == nil && script.advance()
        }
    }
}

/// Runs `body` with every choice at its first value. A generated machine loads a state into the author's struct this
/// way when a stored property starts at `#anyOf`: Swift takes that start in every initializer, and the loading one
/// replaces it at once.
@inlinable
func withFirstChoices<Output>(_ body: () throws -> Output) rethrows -> Output {
    let script = ChoiceScript()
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
    knownFormalValueOrder(of: Domain.Element.self).sort(&members)
    return members
}

/// Runs `step`, an author's method that makes a choice, on the author's struct in place, as a running model takes it:
/// each `#oneOf` takes its values in a random order, and a run that is refused is followed by a run with the next
/// value, as `forEachSuccessor` does on copies. A refused run wrote nothing, because the compiler sends a step here
/// only when every choice and every refusal comes before its first write. When every run is refused, the last refusal
/// is thrown.
///
/// Inside a run that already enumerates choices (a check, which tries every value: `forEachSuccessor`, `everyPick`; or
/// a holder's step that picks), `step` runs once, on that run's values. With neither a picker nor a script `step` runs
/// once as it is: a step that reaches a member may pick or may not, and one that does pick stops at its `#oneOf`, so no
/// caller takes a step that picks that way.
@_documentation(visibility: internal)
@inlinable
public func _pickInPlace<Result>(_ step: () throws -> Result) throws -> Result {
    guard ChoiceScript.current == nil, let picker = ChoicePicker.picking else { return try step() }
    let script = ChoiceScript(picker: picker)
    return try ChoiceScript.$current.withValue(script) {
        // When every value is refused, the refusal said is the same whatever order the values were tried in.
        var first: Refused?
        while true {
            do {
                // A step the author's method takes inside this one, such as a member's, is not the application's.
                return try ChoicePicker.$current.withValue(ChoicePicker.never) { try step() }
            } catch let refusal as Refused {
                RefusalReasons.note(refusal.reason)
                if first.map({ refusal.description < $0.description }) ?? true { first = refusal }
                guard script.advance() else { throw first ?? refusal }
            }
        }
    }
}

/// A member's turn whose outputs reach an `@Outputs(of:)` method, taken through `_pickInPlace`: a turn that refuses
/// (false) tries the next value of the choices it made, as a refused step does. False when every value refuses.
@_documentation(visibility: internal)
@inlinable
public func _pickTurnInPlace(_ turn: () throws -> Bool?) throws -> Bool? {
    do {
        return try _pickInPlace { () throws -> Bool? in
            let taken = try turn()
            if taken == false { throw Refusal(reason: "The member's turn refused") }
            return taken
        }
    } catch is Refusal {
        return false
    }
}

/// Each outcome of `run` over every combination of the choices it makes, in the check's order: `run` takes one step on a
/// fresh copy and gives nil when the step is refused. A step that picks in place (`_pickInPlace`) takes the values of
/// the current run of this script, so the checker sees every pick without a machine around the step.
func everyPick<Outcome>(_ run: () -> Outcome?) -> [Outcome] {
    let script = ChoiceScript()
    return ChoiceScript.$current.withValue(script) {
        ChoicePicker.$current.withValue(ChoicePicker.never) {
            var outcomes: [Outcome] = []
            repeat {
                if let outcome = run() { outcomes.append(outcome) }
            } while script.advance()
            return outcomes
        }
    }
}
