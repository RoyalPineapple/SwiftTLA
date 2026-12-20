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
    @inlinable public static func equal(_ lhs: Int, _ rhs: Int) -> Bool { lhs == rhs }
    @inlinable public static func hash(_ value: Int, into hasher: inout Hasher) { hasher.combine(value) }
}

extension String: FormalCollectionElement {
    @inlinable public static func equal(_ lhs: String, _ rhs: String) -> Bool { lhs == rhs }
    @inlinable public static func hash(_ value: String, into hasher: inout Hasher) { hasher.combine(value) }
}

extension Bool: FormalCollectionElement {
    @inlinable public static func equal(_ lhs: Bool, _ rhs: Bool) -> Bool { lhs == rhs }
    @inlinable public static func hash(_ value: Bool, into hasher: inout Hasher) { hasher.combine(value) }
}

/// A set keyed by the model's declared identity, including when Swift equality groups distinct cases.
package typealias FormalSet<Member: FormalCollectionElement> = _NativeSet<Member>

// The collection operations below are `@inlinable` so a generated model's module specialises
// them for its concrete member types instead of calling generic code that asks the runtime for
// metadata and witness tables on every call.

@usableFromInline
package struct _NativeIdentityKey<Identity: _NativeSetIdentity>: Hashable, Sendable {
    @usableFromInline package let value: Identity.IdentifiedValue

    @inlinable package init(value: Identity.IdentifiedValue) { self.value = value }

    @inlinable package static func == (lhs: Self, rhs: Self) -> Bool { Identity.equal(lhs.value, rhs.value) }
    @inlinable package func hash(into hasher: inout Hasher) { Identity.hash(value, into: &hasher) }
}

/// Typed set storage that does not consult source-defined equality or hashing.
///
/// Members keep their insertion order. A set of more than `hashedThreshold` members also keeps
/// each member's hash under the identity, in member order, and an open-addressed index over those
/// hashes, so a lookup compares a probe only with members of equal hash. A smaller set compares
/// members directly: computing the probe's hash costs more than the comparisons it would save.
@_documentation(visibility: internal)
public struct _NativeSet<Identity: _NativeSetIdentity>: Hashable, Sendable,
    RandomAccessCollection, SetAlgebra, ExpressibleByArrayLiteral {
    public typealias Element = Identity.IdentifiedValue
    @usableFromInline package var elements: [Element]
    /// `memberHash` of each member, in member order, while `elements.count > hashedThreshold`; empty otherwise.
    @usableFromInline package var hashes: [Int]
    /// Empty with `hashes`; otherwise a power-of-two table at most half full of member index + 1, 0 when free.
    @usableFromInline package var slots: [Int]

    /// The largest set that keeps no hashes. Hashing a probe costs about as much as comparing it
    /// with 100 small records or 30 small sets (release build, Linux), and the sets of the corpus
    /// models read for this (Nano, TuringPaxos) stay below 64 members.
    @inlinable package static var hashedThreshold: Int { 64 }

    /// The member's hash under the identity: the value `hash(into:)` combines for it.
    @inlinable package static func memberHash(_ member: Element) -> Int {
        var hasher = Hasher()
        Identity.hash(member, into: &hasher)
        return hasher.finalize()
    }

    /// Members already distinct under the identity, in order.
    @inlinable package init(distinctMembers: [Element]) {
        elements = distinctMembers
        hashes = []
        slots = []
        if _CandidateIndexPolicy.usesSlots(candidateCount: distinctMembers.count, linearLimit: Self.hashedThreshold) {
            rebuildIndex(hashes: distinctMembers.map(Self.memberHash))
        }
    }

    /// Keeps `hashes` (one per member, in order) and indexes them, or drops both at or below the threshold.
    @inlinable package mutating func rebuildIndex(hashes kept: [Int]) {
        guard _CandidateIndexPolicy.usesSlots(candidateCount: elements.count, linearLimit: Self.hashedThreshold) else {
            hashes = []
            slots = []
            return
        }
        hashes = kept
        let capacity = _CandidateIndexPolicy.capacityFor(candidateCount: hashes.count, from: 1)
        slots = Array(repeating: 0, count: capacity)
        for index in hashes.indices {
            var slot = _CandidateIndexPolicy.firstSlot(hash: hashes[index], capacity: capacity)
            while _CandidateIndexPolicy.occupied(slots[slot]) {
                slot = _CandidateIndexPolicy.nextSlot(position: slot, capacity: capacity)
            }
            slots[slot] = index + 1
        }
    }

    @inlinable public init() {
        elements = []
        hashes = []
        slots = []
    }
    @inlinable public init<S: Sequence>(_ values: S) where S.Element == Element {
        var seen = Set<_NativeIdentityKey<Identity>>()
        self.init(distinctMembers: values.filter { seen.insert(_NativeIdentityKey(value: $0)).inserted })
    }
    @inlinable public init(arrayLiteral elements: Element...) { self.init(elements) }

    @inlinable public var startIndex: Int { elements.startIndex }
    @inlinable public var endIndex: Int { elements.endIndex }
    @inlinable public func index(after index: Int) -> Int { elements.index(after: index) }
    @inlinable public func index(before index: Int) -> Int { elements.index(before: index) }
    @inlinable public subscript(index: Int) -> Element { elements[index] }
    @inlinable public var isEmpty: Bool { elements.isEmpty }
    @inlinable public var count: Int { elements.count }

    /// In a set that keeps hashes: the position of the member equal to `member`, whose hash is
    /// `hash`, or nil and the free slot where `member` would be indexed.
    @inlinable package func indexed(_ member: Element, hash: Int) -> (position: Int?, freeSlot: Int) {
        var slot = _CandidateIndexPolicy.firstSlot(hash: hash, capacity: slots.count)
        while _CandidateIndexPolicy.occupied(slots[slot]) {
            let index = slots[slot] - 1
            if _CandidateIndexPolicy.compares(storedHash: hashes[index], hash: hash) && Identity.equal(elements[index], member) {
                return (index, slot)
            }
            slot = _CandidateIndexPolicy.nextSlot(position: slot, capacity: slots.count)
        }
        return (nil, slot)
    }

    /// The position of the member equal to `member`, comparing only members whose hash is `hash`.
    @inlinable package func position(of member: Element, hash: Int) -> Int? { indexed(member, hash: hash).position }

    /// The position of the member equal to `member`, and the probe's hash when this set keeps hashes.
    @inlinable package func lookup(_ member: Element) -> (position: Int?, hash: Int?) {
        if hashes.isEmpty {
            for index in elements.indices where Identity.equal(elements[index], member) { return (index, nil) }
            return (nil, nil)
        }
        let hash = Self.memberHash(member)
        return (position(of: member, hash: hash), hash)
    }

    /// Appends a member not in the set; `hash` is its hash when this set keeps hashes.
    @inlinable package mutating func appendNew(_ member: Element, hash: Int?) {
        elements.append(member)
        guard let hash else {
            if _CandidateIndexPolicy.usesSlots(candidateCount: elements.count, linearLimit: Self.hashedThreshold) {
                rebuildIndex(hashes: elements.map(Self.memberHash))
            }
            return
        }
        hashes.append(hash)
        if _CandidateIndexPolicy.grows(candidateCount: hashes.count, capacity: slots.count) {
            rebuildIndex(hashes: hashes)
        } else {
            slots[indexed(member, hash: hash).freeSlot] = elements.count
        }
    }

    @inlinable public func contains(_ member: Element) -> Bool { lookup(member).position != nil }
    @inlinable @discardableResult
    public mutating func insert(_ member: Element) -> (inserted: Bool, memberAfterInsert: Element) {
        let found = lookup(member)
        if let index = found.position { return (false, elements[index]) }
        appendNew(member, hash: found.hash)
        return (true, member)
    }
    @inlinable @discardableResult
    public mutating func update(with member: Element) -> Element? {
        let found = lookup(member)
        guard let index = found.position else {
            appendNew(member, hash: found.hash)
            return nil
        }
        let old = elements[index]
        elements[index] = member
        if let hash = found.hash { hashes[index] = hash }
        return old
    }
    @inlinable @discardableResult
    public mutating func remove(_ member: Element) -> Element? {
        guard let index = lookup(member).position else { return nil }
        let removed = elements.remove(at: index)
        if !hashes.isEmpty {
            // Later members move down one position, so the index is rebuilt from the kept hashes.
            var kept = hashes
            kept.remove(at: index)
            rebuildIndex(hashes: kept)
        }
        return removed
    }
    // Each result lists this set's members first, then the other's, in their orders, as
    // deduplicating the concatenation does.
    @inlinable public func union(_ other: Self) -> Self {
        var result = self
        for member in other.elements { result.insert(member) }
        return result
    }
    @inlinable public func intersection(_ other: Self) -> Self { Self(distinctMembers: elements.filter(other.contains)) }
    @inlinable public func symmetricDifference(_ other: Self) -> Self {
        Self(distinctMembers: elements.filter { !other.contains($0) } + other.elements.filter { !contains($0) })
    }
    @inlinable public mutating func formUnion(_ other: Self) { self = union(other) }
    @inlinable public mutating func formIntersection(_ other: Self) { self = intersection(other) }
    @inlinable public mutating func formSymmetricDifference(_ other: Self) { self = symmetricDifference(other) }
    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.count == rhs.count else { return false }
        // Equal counts: both keep hashes or neither does.
        if lhs.hashes.isEmpty { return lhs.elements.allSatisfy(rhs.contains) }
        for index in lhs.elements.indices where rhs.position(of: lhs.elements[index], hash: lhs.hashes[index]) == nil {
            return false
        }
        return true
    }
    @inlinable public func hash(into hasher: inout Hasher) {
        var unordered = 0
        if hashes.isEmpty {
            // Every `Hasher()` in a process starts in the same state, so a copy of one is a fresh hasher.
            let fresh = Hasher()
            for member in elements {
                var memberHasher = fresh
                Identity.hash(member, into: &memberHasher)
                unordered ^= memberHasher.finalize()
            }
        } else {
            for hash in hashes { unordered ^= hash }
        }
        hasher.combine(count)
        hasher.combine(unordered)
    }
}

extension _NativeSet {
    /// The same members under this set's identity, or nil when two source
    /// members are one member under it.
    @inlinable
    package init?<Source>(relabeling source: _NativeSet<Source>) where Source.IdentifiedValue == Element {
        var seen = Set<_NativeIdentityKey<Identity>>(minimumCapacity: source.count)
        for member in source where !seen.insert(_NativeIdentityKey(value: member)).inserted { return nil }
        self.init(distinctMembers: Array(source))
    }
}

extension _NativeSet: _NativeSetIdentity, FormalCollectionElement where Identity: FormalCollectionElement {
    @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }
    @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value) }
}

extension _NativeSet: FormalSetValue where Identity.IdentifiedValue: TLAValueType {}

extension _NativeSet: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible where Identity.IdentifiedValue: TLAValueType {
    public static var defaultValue: Self { [] }
    public static var formalValueShape: FormalValueShape { .set(Element.formalValueShape) }
    @inlinable public static var _formalKind: _FormalKind { .set }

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
    @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }

    @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        let fresh = Hasher()
        var unordered = 0
        for member in value.elements {
            var memberHasher = fresh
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
