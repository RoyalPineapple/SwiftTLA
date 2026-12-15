// Plain-Swift statements of a model action. The compiler reads them from the action's source and lowers them to
// the step's formal meaning; Swift only type-checks them, so calling them at run time is a programming error.
// They stay available, since `unavailable` would also stop Swift from type-checking the action that names them.

/// Enables the action only when `condition` holds: the step's `await condition` (`Guard`).
public func require(_ condition: Bool) { // swiftlint:disable:this unavailable_function
    preconditionFailure("require(_:) is only meaningful inside a model action.")
}

/// Chooses any element of `elements`: `let x = oneOf(s)` is `with (x \in s)`, one successor for each element.
public func oneOf<Elements: Sequence>(_ elements: Elements) -> Elements.Element { // swiftlint:disable:this unavailable_function
    preconditionFailure("oneOf(_:) is only meaningful inside a model action.")
}
