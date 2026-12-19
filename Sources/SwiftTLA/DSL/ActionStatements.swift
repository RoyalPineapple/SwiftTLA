// The model words are macros of SwiftTLAMacros: `try #when(c)`, `try #oneOf(s)`, `#anyOf(s)` and
// `#choose(from: s) { test }`. Each expands to a call of one function below, so a check or a machine runs it when it
// calls the author's compiled method. The compiler reads the words from the method's source for the model's formal
// meaning. `randomElement` and `printValue` run the same way.

/// `try #when(condition)`: enables the step only when `condition` holds.
///
/// A false condition stops the step. Its writes go to a copy of the state, so none of them lands.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _when(_ condition: Bool) throws {
    if !condition { throw Refused() }
}

/// `#choose(from: members) { test }`: one fixed member of `members` that passes `test`, TLA+'s
/// `CHOOSE x \in members : test`. Equal collections give the same member in every run, because the choice is the first
/// passing member in the order of the formal values. A `Set` has no such order of its own, so `first(where:)` on a
/// `Set` can give another member each time.
@_documentation(visibility: internal)
@inlinable
public func _choose<Members: Sequence>(
    from members: Members, where test: (Members.Element) throws -> Bool
) rethrows -> Members.Element where Members.Element: TLAValueType {
    // Integers and the values of a finite type compare in TLA+'s order without building a formal value.
    if let precedes = knownFormalValueOrder(of: Members.Element.self).direct {
        var chosen: Members.Element?
        for member in members where try test(member) {
            if let held = chosen, !precedes(member, held) { continue }
            chosen = member
        }
        guard let chosen else { preconditionFailure("#choose(from:) found no member that passes the test.") }
        return chosen
    }
    // Any other member builds its formal value once.
    var chosen: (member: Members.Element, value: TLAValue)?
    for member in members where try test(member) {
        let value = member.tlaValue
        if let held = chosen, !(value < held.value) { continue }
        chosen = (member, value)
    }
    guard let chosen else { preconditionFailure("#choose(from:) found no member that passes the test.") }
    return chosen.member
}

/// `try #oneOf(elements)`: any element of `elements`. `let x = try #oneOf(s)` is `with (x \in s)`, one successor for
/// each element.
///
/// Each run of the step builds the collection again, and an array made from a set, such as `set.filter { … }` or
/// `Array(set)`, can list the same members in another order in each run. So the first run that asks keeps the order it
/// saw, and the later runs of the step take their member from that order, as for a `Set`. Indexing each run's own
/// array could take one member twice and never take another.
@_documentation(visibility: internal)
@inlinable
public func _oneOf<Elements: RandomAccessCollection>(
    _ elements: @autoclosure () throws -> Elements
) throws -> Elements.Element where Elements.Element: Sendable {
    guard let script = ChoiceScript.current else {
        preconditionFailure("#oneOf is only meaningful while a check or a machine runs the step.")
    }
    // A step runs once for each member. Only the first of those runs builds the collection.
    if let order = script.knownOrder(of: Elements.Element.self) { return try script.choose(fromKnown: order) }
    return try script.choose(from: elements())
}

/// `try #oneOf(elements)` for elements without an order of their own, such as the members of a `Set`.
///
/// The step offers integers and the values of a finite type in TLA+'s order of values, which equal sets share. Members
/// of any other type keep the order the collection gave them in this step; equal sets can list them differently, so
/// the order in which a check finds the successors of such a step can differ from run to run. The successors do not.
@_documentation(visibility: internal)
@inlinable
public func _oneOf<Elements: Collection>(
    _ elements: @autoclosure () throws -> Elements
) throws -> Elements.Element where Elements.Element: Sendable {
    guard let script = ChoiceScript.current else {
        preconditionFailure("#oneOf is only meaningful while a check or a machine runs the step.")
    }
    if let order = script.knownOrder(of: Elements.Element.self) { return try script.choose(fromKnown: order) }
    var order = Array(try elements())
    // Integers and finite types sort for almost nothing. Any other member would build a formal value to sort, in
    // every state, and no result of a check depends on the order: the script keeps this order for the whole step.
    let formalOrder = knownFormalValueOrder(of: Elements.Element.self)
    if formalOrder.isDirect { formalOrder.sort(&order) }
    return try script.choose(from: order)
}

/// TLA+'s order of formal values when `Element` is a formal value type; `nil` for any other element.
///
/// The order of a type never changes, so it is worked out once for each type and kept.
@inlinable
func formalValueOrder<Element>(of type: Element.Type) -> (@Sendable (Element, Element) -> Bool)? {
    knownFormalValueOrder(of: type).precedes
}

/// TLA+'s order of formal values for `Element`, worked out once for each type and kept.
@inlinable
func knownFormalValueOrder<Element>(of _: Element.Type) -> _FormalValueOrder<Element> {
    let key = ObjectIdentifier(Element.self)
    if let known = _formalValueOrders.withLock({ $0[key] }) as? _FormalValueOrder<Element> { return known }
    let made = _FormalValueOrder<Element>.make()
    _formalValueOrders.withLock { $0[key] = made }
    return made
}

@usableFromInline let _formalValueOrders = Locked<[ObjectIdentifier: any _AnyFormalValueOrder]>([:])

@usableFromInline
protocol _AnyFormalValueOrder: AnyObject, Sendable {}

/// TLA+'s order of the values of one type.
@usableFromInline
final class _FormalValueOrder<Element>: _AnyFormalValueOrder {
    @usableFromInline let precedes: (@Sendable (Element, Element) -> Bool)?
    /// Whether `precedes` compares without building a formal value for each comparison: for integers and finite types.
    @usableFromInline let isDirect: Bool

    init(precedes: (@Sendable (Element, Element) -> Bool)?, isDirect: Bool = false) {
        self.precedes = precedes
        self.isDirect = isDirect
    }

    /// Sorts `values` into TLA+'s order. A type that must build a formal value to compare builds one for each value,
    /// not two for each comparison. Values of a type with no formal order keep their places.
    @inlinable
    func sort(_ values: inout [Element]) {
        guard values.count > 1, let precedes else { return }
        if isDirect {
            values.sort(by: precedes)
        } else {
            values = Self.sortedByFormalValue(values, else: precedes)
        }
    }

    @usableFromInline
    static func sortedByFormalValue(_ values: [Element], else precedes: (Element, Element) -> Bool) -> [Element] {
        let keyed = values.compactMap { value in (value as? any TLAValueType).map { (value: value, formal: $0.tlaValue) } }
        guard keyed.count == values.count else { return values.sorted(by: precedes) }
        return keyed.sorted { $0.formal < $1.formal }.map { $0.value }
    }

    /// `precedes` when it compares without building formal values; `nil` otherwise.
    @inlinable
    var direct: (@Sendable (Element, Element) -> Bool)? { isDirect ? precedes : nil }

    @usableFromInline
    static func make() -> _FormalValueOrder<Element> {
        // Integers and the values of a finite type compare without building a formal value for each comparison.
        let direct: (any _AnyFormalValueOrder)? = if Element.self == Int.self {
            _FormalValueOrder<Int>(precedes: { $0 < $1 }, isDirect: true)
        } else if let finite = Element.self as? any FiniteTLAValueDomain.Type {
            rankOrder(of: finite)
        } else {
            nil
        }
        if let direct = direct as? _FormalValueOrder<Element> { return direct }
        guard Element.self is any TLAValueType.Type else { return _FormalValueOrder(precedes: nil) }
        return _FormalValueOrder(precedes: { left, right in
            guard let left = left as? any TLAValueType, let right = right as? any TLAValueType else { return false }
            return left.tlaValue < right.tlaValue
        })
    }

    /// The order of a finite type by the position of each value among all of the type's values in TLA+'s order.
    private static func rankOrder<Finite: FiniteTLAValueDomain>(of _: Finite.Type) -> any _AnyFormalValueOrder {
        let ordered = Finite.finiteValues.map { (value: $0, formal: $0.tlaValue) }.sorted { $0.formal < $1.formal }
        var ranks: [Finite: Int] = [:]
        var rank = 0
        for index in ordered.indices {
            if index > 0, ordered[index - 1].formal < ordered[index].formal { rank += 1 }
            ranks[ordered[index].value] = rank
        }
        let known = ranks
        return _FormalValueOrder<Finite>(precedes: { left, right in
            guard let left = known[left], let right = known[right] else { return left.tlaValue < right.tlaValue }
            return left < right
        }, isDirect: true)
    }
}

/// `#anyOf(elements)`: the values a state property starts from, `private(set) var ready = #anyOf(0...1)`. A check
/// starts from each of them.
@_documentation(visibility: internal)
@inlinable
public func _anyOf<Elements: Collection>(_ elements: Elements) -> Elements.Element {
    guard let script = ChoiceScript.current, let index = try? script.choose(among: elements.count) else {
        preconditionFailure("#anyOf needs a value to start from, while a check or a machine builds the model.")
    }
    return elements[elements.index(elements.startIndex, offsetBy: index)]
}

/// `#anyOf(Array.all(of: alphabet))`: an initial sequence selected from `Seq(S)`. A supplied initial state can check
/// membership in this domain.
@_documentation(visibility: internal)
public func _anyOf<Element: Hashable & Sendable>(_ domain: Array<Element>.UnboundedDomain) -> [Element] { [] }

/// The values an action parameter ranges over, written on the parameter: `@In(0...2) ballot: Int`, or a model
/// property by key path, `@In(\Self.ballots) ballot: Int`, which may be computed from the configuration. A Bool or
/// finite-enum parameter needs none; an Int or String has infinitely many values, so it needs one. Inside the action
/// the parameter is its plain value. On a configuration `let`, the same spelling is the `In` macro of SwiftTLAMacros:
/// Swift applies a property wrapper to a parameter and an attached macro to a stored property.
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

/// The strength argument of `@Fair`: `@Fair(.strong)`. Without it the mark asks for weak fairness.
/// The compiler reads the attribute's source; the value is never used. It has one case so that Swift rejects a
/// repeated or misplaced argument, such as `@Fair(.each, .strong)`.
public enum FairStrength: Sendable {
    case strong
}

/// The scope argument of `@Fair`: `@Fair(.each)` is fair to each choice of an action's parameters, TLA+
/// `\A p: WF_vars(A(p))`, instead of to the action as a whole, `WF_vars(\E p: A(p))`.
/// The compiler reads the attribute's source; the value is never used.
public enum FairScope: Sendable {
    case each
}

/// A temporal property of a struct model: `@TLAName("Liveness") @Temporal var liveness: TemporalProperty { .leadsTo(a, b) }`.
/// The compiler reads the formula's shape once, from the source. The checker calls the property in each state it asks
/// about and reads the truth values of the formula's leaves.
public typealias TemporalProperty = TemporalCondition<Bool>

extension Dictionary where Value: Hashable {
    /// Every dictionary that maps each of `keys` to one of `values`: TLA+ `[keys -> values]`.
    /// `#anyOf(Dictionary.all(from: nodes, to: [true, false]))` starts a model in each of them.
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

/// Prints `value` and holds: TLC's `PrintT`. Use it as a condition, `try #when(printValue(x))`.
///
/// While a machine runs the action, a value that an earlier run of the same step printed at the same call is not
/// printed again: the runs for each `#oneOf` choice are one evaluation of the action.
public func printValue<Value: TLAValueType>(_ value: Value) -> Bool {
    printAuthoredValue(value.tlaValue)
    return true
}

/// Prints `value` and gives `result`: TLC's `Print(value, result)`.
public func printValue<Value: TLAValueType, Result: TLAValueType>(_ value: Value, returning result: Result) -> Result {
    printAuthoredValue(value.tlaValue)
    return result
}

/// One member of `domain`, drawn at random: TLC's `RandomElement`. A check follows the member it draws, not every
/// member; use `#oneOf` for a choice that the check must try in full.
///
/// While a machine runs the action, every run of one step gets the same member from the same call, so the runs for
/// the step's `#oneOf` choices all see one draw. An empty `domain` stops the program.
public func randomElement<Member: Sendable>(from domain: Set<Member>) -> Member {
    if let scope = ChoiceScript.current?.runScope { return scope.draw(from: domain) }
    return anyMember(of: domain)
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
