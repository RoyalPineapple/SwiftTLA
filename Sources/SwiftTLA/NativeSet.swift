/// Field identity supplied by the compiler for generated native collections.
@_documentation(visibility: internal)
public protocol _NativeSetIdentity: Sendable {
    associatedtype IdentifiedValue: Sendable
    static func equal(_ lhs: IdentifiedValue, _ rhs: IdentifiedValue) -> Bool
    static func hash(_ value: IdentifiedValue, into hasher: inout Hasher)
}

/// A model type whose formal equality and hash operations are supplied by the compiler.
public protocol FormalCollectionElement: TLAValueType, _NativeSetIdentity where IdentifiedValue == Self {}

extension Int: FormalCollectionElement {
    public static func equal(_ lhs: Int, _ rhs: Int) -> Bool { lhs == rhs }
    public static func hash(_ value: Int, into hasher: inout Hasher) { hasher.combine(value) }
}

extension Bool: FormalCollectionElement {
    public static func equal(_ lhs: Bool, _ rhs: Bool) -> Bool { lhs == rhs }
    public static func hash(_ value: Bool, into hasher: inout Hasher) { hasher.combine(value) }
}

/// A set keyed by the model's declared identity, including when Swift equality groups distinct cases.
public typealias FormalSet<Member: FormalCollectionElement> = _NativeSet<Member>

struct _NativeIdentityKey<Identity: _NativeSetIdentity>: Hashable, Sendable {
    let value: Identity.IdentifiedValue

    static func == (lhs: Self, rhs: Self) -> Bool { Identity.equal(lhs.value, rhs.value) }
    func hash(into hasher: inout Hasher) { Identity.hash(value, into: &hasher) }
}

/// Typed set storage that does not consult source-defined equality or hashing.
@_documentation(visibility: internal)
public struct _NativeSet<Identity: _NativeSetIdentity>: Hashable, Sendable,
    RandomAccessCollection, SetAlgebra, ExpressibleByArrayLiteral {
    public typealias Element = Identity.IdentifiedValue
    private var elements: [Element]

    public init() { elements = [] }
    public init<S: Sequence>(_ values: S) where S.Element == Element {
        var seen = Set<_NativeIdentityKey<Identity>>()
        elements = values.filter { seen.insert(_NativeIdentityKey(value: $0)).inserted }
    }
    public init(arrayLiteral elements: Element...) { self.init(elements) }

    public var startIndex: Int { elements.startIndex }
    public var endIndex: Int { elements.endIndex }
    public func index(after index: Int) -> Int { elements.index(after: index) }
    public func index(before index: Int) -> Int { elements.index(before: index) }
    public subscript(index: Int) -> Element { elements[index] }
    public var isEmpty: Bool { elements.isEmpty }
    public var count: Int { elements.count }

    public func contains(_ member: Element) -> Bool {
        for index in elements.indices where Identity.equal(elements[index], member) {
            return true
        }
        return false
    }
    @discardableResult
    public mutating func insert(_ member: Element) -> (inserted: Bool, memberAfterInsert: Element) {
        if let old = elements.first(where: { Identity.equal($0, member) }) { return (false, old) }
        elements.append(member)
        return (true, member)
    }
    @discardableResult
    public mutating func update(with member: Element) -> Element? {
        guard let index = elements.firstIndex(where: { Identity.equal($0, member) }) else {
            elements.append(member)
            return nil
        }
        let old = elements[index]
        elements[index] = member
        return old
    }
    @discardableResult
    public mutating func remove(_ member: Element) -> Element? {
        guard let index = elements.firstIndex(where: { Identity.equal($0, member) }) else { return nil }
        return elements.remove(at: index)
    }
    public func union(_ other: Self) -> Self { Self(elements + other.elements) }
    public func intersection(_ other: Self) -> Self { Self(elements.filter(other.contains)) }
    public func symmetricDifference(_ other: Self) -> Self {
        Self(elements.filter { !other.contains($0) } + other.elements.filter { !contains($0) })
    }
    public mutating func formUnion(_ other: Self) { self = union(other) }
    public mutating func formIntersection(_ other: Self) { self = intersection(other) }
    public mutating func formSymmetricDifference(_ other: Self) { self = symmetricDifference(other) }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.elements.allSatisfy(rhs.contains)
    }
    public func hash(into hasher: inout Hasher) {
        var unordered = 0
        for member in elements {
            var memberHasher = Hasher()
            Identity.hash(member, into: &memberHasher)
            unordered ^= memberHasher.finalize()
        }
        hasher.combine(count)
        hasher.combine(unordered)
    }
    // shortcut: membership scans resolved values; use compiler-keyed buckets if profiling warrants them.
}

extension _NativeSet {
    /// The same members under this set's identity, or nil when two source
    /// members are one member under it.
    init?<Source>(relabeling source: _NativeSet<Source>) where Source.IdentifiedValue == Element {
        var seen = Set<_NativeIdentityKey<Identity>>(minimumCapacity: source.count)
        for member in source where !seen.insert(_NativeIdentityKey(value: member)).inserted { return nil }
        elements = Array(source)
    }
}

extension _NativeSet: _NativeSetIdentity, FormalCollectionElement where Identity: FormalCollectionElement {
    public static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }
    public static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value) }
}

extension _NativeSet: FormalSetValue where Identity.IdentifiedValue: TLAValueType {}

extension _NativeSet: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible where Identity.IdentifiedValue: TLAValueType {
    public static var defaultValue: Self { [] }
    public static var formalValueShape: FormalValueShape { .set(Element.formalValueShape) }

    public var sourceIssue: SourceModelIssue? {
        if let issue = lazy.compactMap(\.sourceIssue).first { return issue }
        guard Set<TLAValue>(map(\.tlaValue)).count == count else {
            return .formalDeclaration(kind: "set", name: nil,
                problem: "distinct Swift members have the same formal value")
        }
        return nil
    }

    public var tlaValue: TLAValue { .set(Set<TLAValue>(map(\.tlaValue))) }

    /// Members are distinct under the identity, so equal counts and containment are set equality.
    public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }

    public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        var unordered = 0
        for member in value.elements {
            var memberHasher = Hasher()
            Element._formalHash(member, into: &memberHasher)
            unordered ^= memberHasher.finalize()
        }
        _FormalHash.set(count: value.count, unordered: unordered, into: &hasher)
    }

    public init?(formalValue: TLAValue) {
        guard case .set(let members) = formalValue else { return nil }
        self.init()
        for member in members {
            guard let value = Element(formalValue: member), value.preservesFormalValue(member),
                  insert(value).inserted else { return nil }
        }
    }
}
