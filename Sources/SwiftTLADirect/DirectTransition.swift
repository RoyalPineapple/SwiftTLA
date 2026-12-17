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
