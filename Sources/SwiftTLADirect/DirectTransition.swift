/// The state after one run of `body` on a copy of `state`, with the choices of `script`.
///
/// This is the only place a transition runs, for a check and for a machine alike. `state` is never written:
/// when `body` refuses or fails, the copy is dropped and the caller still holds the state it had.
@inlinable
package func successor<Model: DirectModel, Output>(
    of state: Model,
    choosing choices: [Int],
    with script: ChoiceScript,
    _ body: (inout Model) throws -> Output
) throws -> (state: Model, output: Output) {
    script.start(choices)
    var copy = state
    let output = try body(&copy)
    return (copy, output)
}

/// A running model. `send` is its only way to change state.
public struct DirectMachine<Model: DirectModel>: Sendable {
    @usableFromInline var current: Model

    @inlinable public var state: Model { current }

    @inlinable
    public init(_ initial: Model) { current = initial }

    /// Runs `action` and keeps its result. When the action refuses or fails, the error is thrown and the state
    /// stays as it was. `choices` gives the index each `oneOf` of the action takes, in order.
    @inlinable
    public mutating func send(choosing choices: [Int] = [], _ action: (inout Model) throws -> Void) throws {
        let script = ChoiceScript()
        current = try ChoiceScript.$current.withValue(script) {
            try successor(of: current, choosing: choices, with: script, action).state
        }
    }
}

/// Runs `body` on a copy of `state` once for each combination of its choices, and gives each state it leaves to
/// `visit`. A run that refuses gives none. `state` is never written.
///
/// A generated machine steps through this function, so the step it checks is the author's compiled method.
@inlinable
public func forEachSuccessor<Model>(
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
/// way when a stored property starts at `anyOf`: Swift takes that start in every initializer, and the loading one
/// replaces it at once.
@inlinable
public func withFirstChoices<Output>(_ body: () throws -> Output) rethrows -> Output {
    let script = ChoiceScript()
    script.start([])
    return try ChoiceScript.$current.withValue(script, operation: body)
}

/// Any element of `values`, for a state property's starting value.
@inlinable
public func startingValue<Values: Collection>(among values: Values) -> Values.Element {
    guard let script = ChoiceScript.current, let index = try? script.choose(among: values.count) else {
        preconditionFailure("anyOf(_:) needs a value to start from, while a check or a machine builds the model.")
    }
    return values[values.index(values.startIndex, offsetBy: index)]
}
