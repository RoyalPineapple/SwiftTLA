/// Values supplied when a generated model evaluates a predicate during checking.
public enum Checking {
    /// The one-based level of the current state, including the initial state at level one.
    ///
    /// The model checker binds it while it runs a step or checks a claim of the author's struct. Read anywhere else, it
    /// stops the program.
    public static var level: Int {
        guard let read = _CheckingLevel.current else {
            preconditionFailure("Checking.level has a value only while the model checker runs a step or checks a claim of the model.")
        }
        return read()
    }
}

/// What `Checking.level` reads while the generated machine runs the author's code.
enum _CheckingLevel {
    @TaskLocal static var current: (@Sendable () -> Int)?
}

/// Runs `body`, a step of the author's method, with `Checking.level` reading the level of `context`.
/// A context outside a search, nil or at level zero, binds nothing, so `Checking.level` stops the program.
/// The level is read through the context, so the run records that the step depends on it only when the step reads it.
@_documentation(visibility: internal)
public func _withCheckingLevel<Registers, Result>(
    _ context: CheckingContext<Registers>?, _ body: () throws -> Result
) rethrows -> Result {
    guard let context, context.currentLevel > 0 else { return try body() }
    return try _CheckingLevel.$current.withValue({ context.level }, operation: body)
}

/// Runs `body`, a claim of the author's struct, with `Checking.level` reading `level`, the level the state was found at.
@_documentation(visibility: internal)
public func _withCheckingLevel<Result>(_ level: Int, _ body: () throws -> Result) rethrows -> Result {
    try _CheckingLevel.$current.withValue({ level }, operation: body)
}
