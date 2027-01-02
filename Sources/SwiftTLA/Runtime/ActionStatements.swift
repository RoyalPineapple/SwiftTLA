// The model words are macros of SwiftTLAMacros: `try #when(c)`, `try #oneOf(s)`, `#anyOf(s)` and
// `#choose(from: s) { test }`. Each expands to a call of one function below, so a check or a machine runs it when it
// calls the author's compiled method. The compiler reads the words from the method's source for the model's formal
// meaning.

/// `try #when(condition)` or `try #when(condition, "reason")`: enables the step only when `condition` holds.
///
/// A false condition stops the step. Its writes go to a copy of the state, so none of them lands. An application that
/// sends the action gets `reason` in the `GeneratedMachineError.noMatchingSuccessor` it throws: the author's, or the
/// condition's own text that the macro writes for a `#when` without one.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _when(_ condition: Bool, _ reason: StaticString) throws(Refusal) {
    if !condition { throw Refusal(reason: reason) }
}

/// `#choose(from: members) { test }`: one fixed member of `members` that passes `test`, TLA+'s
/// `CHOOSE x \in members : test`. Equal collections give the same member in every run, because the choice is the first
/// passing member in the order of the formal values. A `Set` has no such order of its own, so `first(where:)` on a
/// `Set` can give another member each time.
@_documentation(visibility: internal)
@inlinable
public func _choose<Members: Sequence>(
    from members: Members, where test: (Members.Element) throws -> Bool, choices: ChoiceScript? = nil,
    file: StaticString = #fileID, line: UInt = #line
) rethrows -> Members.Element where Members.Element: TLAValueType {
    // Swapping is unsafe as soon as a second member passes the actual predicate.
    var multipleMatches = choices?.multipleMatches
    // Integers and the values of a finite type compare in TLA+'s order without building a formal value.
    if let precedes = knownFormalValueOrder(of: Members.Element.self).direct {
        var chosen: Members.Element?
        for member in members where try test(member) {
            if let held = chosen {
                if let evidence = multipleMatches { evidence.withLock { $0 = true }; multipleMatches = nil }
                if !precedes(member, held) { continue }
            }
            chosen = member
        }
        guard let chosen else { preconditionFailure("#choose(from:) found no member that passes the test.", file: file, line: line) }
        return chosen
    }
    // Any other member builds its formal value once.
    var chosen: (member: Members.Element, value: TLAValue)?
    for member in members where try test(member) {
        let value = member.tlaValue
        if let held = chosen {
            if let evidence = multipleMatches { evidence.withLock { $0 = true }; multipleMatches = nil }
            if !(value < held.value) { continue }
        }
        chosen = (member, value)
    }
    guard let chosen else { preconditionFailure("#choose(from:) found no member that passes the test.", file: file, line: line) }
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
    _ elements: @autoclosure () throws(Refusal) -> Elements, _ empty: StaticString = "A #oneOf has no value to choose", choices: ChoiceScript?
) throws(Refusal) -> Elements.Element where Elements.Element: Sendable {
    guard let script = choices else {
        preconditionFailure("#oneOf is only meaningful while a check or a machine runs the step.")
    }
    // A step runs once for each member. Only the first of those runs builds the collection.
    if let order = script.knownOrder(of: Elements.Element.self) { return try script.choose(fromKnown: order, empty: empty) }
    return try script.choose(from: elements(), empty: empty)
}

/// `try #oneOf(elements)` for elements without an order of their own, such as the members of a `Set`.
///
/// The step offers formal values in TLA+'s order of values, which equal sets share, so a choice by position, such as
/// a seeded simulation's, gives the same member for every instance of the same set.
@_documentation(visibility: internal)
@inlinable
public func _oneOf<Elements: Collection>(
    _ elements: @autoclosure () throws(Refusal) -> Elements, _ empty: StaticString = "A #oneOf has no value to choose", choices: ChoiceScript?
) throws(Refusal) -> Elements.Element where Elements.Element: Sendable {
    guard let script = choices else {
        preconditionFailure("#oneOf is only meaningful while a check or a machine runs the step.")
    }
    if let order = script.knownOrder(of: Elements.Element.self) { return try script.choose(fromKnown: order, empty: empty) }
    var order = Array(try elements())
    knownFormalValueOrder(of: Elements.Element.self).sort(&order)
    return try script.choose(from: order, empty: empty)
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
        let keyed = values.compactMap { value in
            (value as? any TLAValueType).map { (value: value, key: _FormalOrderKey.of($0)) }
        }
        guard keyed.count == values.count else { return values.sorted(by: precedes) }
        return keyed.sorted { $0.key.precedes($1.key) }.map { $0.value }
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

/// A machine binds each finite starting value before calling the initializer.
/// An unbound Swift initializer cannot borrow a choice from an enclosing action.
@_documentation(visibility: internal)
public func _anyOf<Elements: Collection>(_ elements: Elements) -> Elements.Element {
    if elements.isEmpty {
        preconditionFailure("#anyOf cannot construct a value from an empty domain.")
    } else {
        preconditionFailure("#anyOf needs a selected starting value. Use init(using:) or supply the initial state.")
    }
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
    /// Inlinable, so a model's call specializes for its own key and value types: TotalMap.all runs inside `#choose`
    /// and `#oneOf`, where unspecialized generic code spent most of its time looking up type metadata.
    @inlinable
    public static func all<Keys: Sequence, Values: Sequence>(from keys: Keys, to values: Values) -> Set<Self>
    where Keys.Element == Key, Values.Element == Value {
        let domain = Array(Set(keys))
        let choices = Array(Set(values))
        // An odometer over the choice index of each key: every mapping once, each built at its final size.
        guard !domain.isEmpty else { return [Self()] }
        guard !choices.isEmpty else { return [] }
        var digits = [Int](repeating: 0, count: domain.count)
        var result = Set<Self>()
        while true {
            var mapping = Self(minimumCapacity: domain.count)
            for (position, key) in domain.enumerated() { mapping[key] = choices[digits[position]] }
            result.insert(mapping)
            var position = 0
            while position < digits.count {
                digits[position] += 1
                if digits[position] < choices.count { break }
                digits[position] = 0
                position += 1
            }
            if position == digits.count { return result }
        }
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

/// The outcome of one atomic turn inside a process. Pending commits the turn and keeps
/// its position. A pending turn that changes nothing (no field, no output, no send) is no
/// turn at all: the process waits there. Completion commits and supplies the value to the
/// next instruction.
public enum Progress<Value: Sendable>: Sendable {
    case pending
    case completed(Value)
}

extension Progress where Value == Void {
    public static func completed() -> Self { .completed(()) }
}

/// `first` on a `Set` or a `Dictionary` in a checked step: such a collection has no first member, so the check tries
/// each one, as for `#oneOf`, and the app takes whichever its storage lists first. Empty gives `nil`.
@_documentation(visibility: internal)
@inlinable
public func _anyMember<Elements: Collection>(
    _ elements: Elements, _ label: String, choices: ChoiceScript?
) throws(Refusal) -> Elements.Element? where Elements.Element: Sendable {
    guard let script = choices, !elements.isEmpty else { return elements.first }
    script.label(next: label)
    return try _oneOf(elements, choices: script)
}

/// `first` on a stored field of a model whose fields the gate has not typed: a `Set` picks, as `_anyMember` does.
@_documentation(visibility: internal)
@inlinable
public func _firstOfField<Element: Sendable>(
    _ elements: Set<Element>, _: KeyPath<Set<Element>, Element?>, _ label: String, choices: ChoiceScript?
) throws(Refusal) -> Element? {
    try _anyMember(elements, label, choices: choices)
}

/// `first` on a stored field that is not a `Set`: whatever its own `first` is.
@_documentation(visibility: internal)
@inlinable
public func _firstOfField<Value, First>(
    _ value: Value, _ first: KeyPath<Value, First>, _: String, choices _: ChoiceScript?
) throws(Refusal) -> First {
    value[keyPath: first]
}
