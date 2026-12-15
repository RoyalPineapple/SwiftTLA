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

/// The fairness an `@Action` asks for: `@Action("Receive", fairness: .weak)`. `.weak` and `.strong` are fair to the
/// action as a whole (TLA+ `WF_vars(\E p: A(p))`); `.weakForEach` and `.strongForEach` to each choice of its
/// parameters (`\A p: WF_vars(A(p))`).
public enum ActionFairness: Sendable {
    case weak, strong, weakForEach, strongForEach
}

/// A temporal property of a struct model: `@Temporal("Liveness") var liveness: TemporalProperty { .leadsTo(a, b) }`.
/// The compiler reads the property's source; the value is never computed.
public typealias TemporalProperty = TemporalCondition<Bool>

extension TemporalCondition where Expression == Bool {
    /// `[][P(v, v')]_v`: every step that changes `value` relates its value before and after.
    public static func alwaysStep<Value>( // swiftlint:disable:this unavailable_function
        on value: Value, _ predicate: (Value, Value) -> Bool
    ) -> Self {
        preconditionFailure("alwaysStep(on:) is read by the SwiftTLA compiler; it is never evaluated.")
    }
}

extension Dictionary where Value: Hashable {
    /// Every dictionary that maps each of `keys` to one of `values`: TLA+ `[keys -> values]`.
    /// `oneOf(Dictionary.all(from: nodes, to: [true, false]))` starts a model in each of them.
    public static func all<Keys: Sequence, Values: Sequence>(from keys: Keys, to values: Values) -> Set<Self>
    where Keys.Element == Key, Values.Element == Value {
        let choices = Array(Set(values))
        return Set(keys).reduce(into: [Self()]) { partial, key in
            partial = partial.flatMap { dictionary in
                choices.map { value in dictionary.merging([key: value]) { _, new in new } }
            }
        }.reduce(into: Set<Self>()) { $0.insert($1) }
    }
}
