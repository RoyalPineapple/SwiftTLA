// Plain-Swift statements of a model action. The compiler reads them from the action's source and lowers them to
// the step's formal meaning; Swift only type-checks them, so calling them at run time is a programming error.
// They stay available, since `unavailable` would also stop Swift from type-checking the action that names them.

/// Enables the action only when `condition` holds.
public func require(_ condition: Bool) { // swiftlint:disable:this unavailable_function
    preconditionFailure("require(_:) is only meaningful inside a model action.")
}

/// Chooses any element of `elements`: `let x = oneOf(s)` is `with (x \in s)`, one successor for each element.
public func oneOf<Elements: Sequence>(_ elements: Elements) -> Elements.Element { // swiftlint:disable:this unavailable_function
    preconditionFailure("oneOf(_:) is only meaningful inside a model action.")
}

/// The values a state property starts from: `var ready: Int = anyOf(0...1)`. A check starts from each of them.
public func anyOf<Elements: Sequence>(_ elements: Elements) -> Elements.Element { // swiftlint:disable:this unavailable_function
    preconditionFailure("anyOf(_:) is only meaningful as the starting value of a model's state property.")
}

/// An initial sequence selected from `Seq(S)`. A supplied initial state can check membership in this domain.
public func anyOf<Element: Hashable & Sendable>( // swiftlint:disable:this unavailable_function
    _ domain: Array<Element>.UnboundedDomain
) -> [Element] {
    preconditionFailure("Choose an unbounded sequence through the generated model's initial-state interface.")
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

extension Set {
    /// Every subset of the supplied members, including the empty set and the whole set (TLA+ `SUBSET`).
    public static func all<Members: Sequence>(subsetsOf members: Members) -> Set<Self> where Members.Element == Element {
        Set(members).reduce(into: Set<Self>([Self()])) { subsets, member in
            let additions = subsets.map { $0.union([member]) }
            subsets.formUnion(additions)
        }
    }
}

extension Array where Element: Hashable {
    /// All arrays of the requested lengths, allowing repeated elements. A count of zero contributes the empty array.
    public static func all<Members: Sequence, Counts: Sequence>(of members: Members, counts: Counts) -> Set<Self>
    where Members.Element == Element, Counts.Element == Int {
        let alphabet = Set(members)
        return Set(counts).reduce(into: Set<Self>()) { result, count in
            precondition(count >= 0, "Array lengths must be nonnegative.")
            let indices = 0..<count
            for values in Dictionary.all(from: indices, to: alphabet) {
                result.insert(indices.map { values[$0]! })
            }
        }
    }
}

extension Array where Element == Int {
    /// Every nondecreasing array of the requested lengths, allowing repeated elements.
    public static func allSorted<Members: Sequence, Counts: Sequence>(of members: Members, counts: Counts) -> Set<Self>
    where Members.Element == Element, Counts.Element == Int {
        let lengths = Set(counts)
        precondition(lengths.allSatisfy { $0 >= 0 }, "Array lengths must be nonnegative.")
        guard let maximum = lengths.max() else { return [] }
        let alphabet = Set(members).sorted()
        var current: [Self] = [[]]
        var result: Set<Self> = lengths.contains(0) ? [[]] : []
        for offset in 0..<maximum {
            current = current.flatMap { prefix in
                alphabet.filter { member in prefix.last.map { $0 <= member } ?? true }
                    .map { member in prefix + [member] }
            }
            if lengths.contains(offset + 1) { result.formUnion(current) }
        }
        return result
    }
}

extension Array {
    /// Combines each element with the result for the suffix to its right.
    public func foldRight<Result>(
        _ initial: Result, _ combine: (Element, Result) throws -> Result
    ) rethrows -> Result {
        try reversed().reduce(initial) { result, element in try combine(element, result) }
    }

    /// TLA+ subsequence from the first element through `length`. An upper bound beyond the array is invalid.
    public func prefix(length: Int) -> [Element] {
        precondition(length <= count, "The formal prefix length exceeds the sequence length.")
        return Array(prefix(Swift.max(0, length)))
    }
}

extension Array where Element: Hashable & Sendable {
    /// The finite arrays over an alphabet (TLA+ `Seq`). Membership needs no length bound.
    /// Use `all(of:counts:)` when the initial state space must be enumerable.
    public static func all<Members: Sequence>(of members: Members) -> UnboundedDomain where Members.Element == Element {
        UnboundedDomain(alphabet: Set(members))
    }

    /// The domain has no finite enumeration for a nonempty alphabet.
    public struct UnboundedDomain: Sendable {
        fileprivate let alphabet: Set<Element>

        public func contains(_ candidate: [Element]) -> Bool {
            candidate.allSatisfy(alphabet.contains)
        }
    }
}

extension Array.UnboundedDomain: TypedExpression, StateExprConvertible where Element: TLAValueType {
    public var expr: Expr<SetExpr<[Element]>> { Sequences(of: alphabet) }
    public var stateExpr: StateExpr { expr.stateExpr }
}

/// Evaluate the TLC diagnostic operation in a model's checking context.
public func printValue<Value: TLAValueType>(_ value: Value) -> Bool { // swiftlint:disable:this unavailable_function
    preconditionFailure("Evaluate PrintT through the checker.")
}

public func printValue<Value: TLAValueType, Result: TLAValueType>( // swiftlint:disable:this unavailable_function
    _ value: Value, returning result: Result
) -> Result {
    preconditionFailure("Evaluate Print through the checker.")
}

/// Sample one element using the checking context's random stream.
public func randomElement<Member>(from domain: Set<Member>) -> Member { // swiftlint:disable:this unavailable_function
    preconditionFailure("Evaluate RandomElement through the checker.")
}

/// The outcome of one atomic turn inside a process. Pending commits the turn and keeps
/// its position. Completion commits and supplies the value to the next instruction.
public enum Progress<Value: Sendable>: Sendable {
    case pending
    case completed(Value)
}

extension Progress where Value == Void {
    public static func completed() -> Self { .completed(()) }
}
