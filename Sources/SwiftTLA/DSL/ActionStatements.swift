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

/// The values an action parameter ranges over, written on the parameter: `@In(0...2) ballot: Int`, or a model
/// property by key path, `@In(\Self.ballots) ballot: Int`, which may be computed from the configuration. A Bool or
/// finite-enum parameter needs none; an Int or String has infinitely many values, so it needs one. Inside the action
/// the parameter is its plain value.
@propertyWrapper
public struct In<Value> {
    public var wrappedValue: Value

    public init<Domain: Sequence>(wrappedValue: Value, _ domain: Domain) where Domain.Element == Value {
        self.wrappedValue = wrappedValue
    }

    public init<Model, Domain: Sequence>(wrappedValue: Value, _ domain: KeyPath<Model, Domain>) where Domain.Element == Value {
        self.wrappedValue = wrappedValue
    }
}

extension In: Sendable where Value: Sendable {}
