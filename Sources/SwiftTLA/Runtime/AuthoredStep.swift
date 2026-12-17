import SwiftTLADirect

// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    try SwiftTLADirect.forEachSuccessor(of: model, body, visit)
}

/// Builds the author's struct with every `anyOf` at its first value. The machine then sets the state.
@_documentation(visibility: internal)
@inlinable
public func _buildAuthoredModel<Model>(_ build: () throws -> Model) rethrows -> Model {
    try SwiftTLADirect.withFirstChoices(build)
}

/// The value of an action argument that the machine holds with its declaration.
@_documentation(visibility: internal)
@inlinable
public func _authoredArgument<Origin: _NativeFieldOrigin>(_ argument: _NativeFieldValue<Origin>) -> Origin.Value {
    argument.value
}

/// Marks one call of an author's method. The machine writes `try _authoredStep(model.method())` for every method:
/// a method that cannot throw needs no `try` of its own, and this function gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredStep(_ step: Void) throws {}
