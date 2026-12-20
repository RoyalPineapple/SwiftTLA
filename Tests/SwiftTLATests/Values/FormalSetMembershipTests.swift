import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A set above `_NativeSet.hashedThreshold` members keeps each member's hash and compares a probe
/// only with members of equal hash; a smaller one compares every member. Both must give the
/// answers of a plain list deduplicated by the identity's equality, written here independently,
/// in the same order.
@Suite("Set membership and algebra agree with a list witness below and above the hashed threshold")
struct FormalSetMembershipTests {
    /// Integers identified by `value / 2`: 4 and 5 are one member, so an insert can find an equal
    /// member that is a different Swift value.
    enum Halves: _NativeSetIdentity {
        static func equal(_ lhs: Int, _ rhs: Int) -> Bool { lhs / 2 == rhs / 2 }
        static func hash(_ value: Int, into hasher: inout Hasher) { hasher.combine(value / 2) }
    }

    /// Every member hashes alike, so only equality tells members apart.
    enum Colliding: _NativeSetIdentity {
        static func equal(_ lhs: Int, _ rhs: Int) -> Bool { lhs == rhs }
        static func hash(_ value: Int, into hasher: inout Hasher) { hasher.combine(0) }
    }

    /// The witness: a list that keeps the first of each class, in insertion order.
    struct Witness {
        let equal: (Int, Int) -> Bool
        var members: [Int] = []

        func contains(_ value: Int) -> Bool { members.contains { equal($0, value) } }
        mutating func insert(_ value: Int) -> (Bool, Int) {
            if let old = members.first(where: { equal($0, value) }) { return (false, old) }
            members.append(value)
            return (true, value)
        }
        mutating func remove(_ value: Int) -> Int? {
            guard let index = members.firstIndex(where: { equal($0, value) }) else { return nil }
            return members.remove(at: index)
        }
    }

    static let threshold = _NativeSet<Halves>.hashedThreshold
    /// Sizes on both sides of the threshold, and across it.
    static let sizes = [0, 1, threshold - 1, threshold, threshold + 1, 3 * threshold]

    private static func hashValue<Identity>(_ set: _NativeSet<Identity>) -> Int {
        var hasher = Hasher()
        set.hash(into: &hasher)
        return hasher.finalize()
    }

    @Test("insertion keeps the first of each class in order, and membership agrees for every probe", arguments: sizes)
    func insertion(size: Int) {
        var set = _NativeSet<Halves>()
        var witness = Witness(equal: Halves.equal)
        // Each class arrives twice, the second time as the other Swift value of the class.
        let values = (0..<size).map { 2 * $0 } + (0..<size).reversed().map { 2 * $0 + 1 }
        for value in values {
            let inserted = set.insert(value)
            let expected = witness.insert(value)
            #expect(inserted.inserted == expected.0 && inserted.memberAfterInsert == expected.1)
        }
        #expect(Array(set) == witness.members)
        for probe in -3..<(2 * size + 3) { #expect(set.contains(probe) == witness.contains(probe)) }
        #expect(set == _NativeSet<Halves>(values))
        #expect(Self.hashValue(set) == Self.hashValue(_NativeSet<Halves>(values)))
    }

    @Test("removal down across the threshold keeps order, membership, equality and hash")
    func removal() {
        let count = Self.threshold + 6
        var set = _NativeSet<Halves>((0..<count).map { 2 * $0 })
        var witness = Witness(equal: Halves.equal, members: (0..<count).map { 2 * $0 })
        // Remove by the other Swift value of each class, from the middle outwards.
        for index in [count / 2, 0, count - 1, 3, 4, 5, 6, 7, 8, 9, 10] {
            #expect(set.remove(2 * index + 1) == witness.remove(2 * index + 1))
            #expect(Array(set) == witness.members)
            #expect(set == _NativeSet<Halves>(witness.members))
            #expect(Self.hashValue(set) == Self.hashValue(_NativeSet<Halves>(witness.members)))
            for probe in -1..<(2 * count + 1) { #expect(set.contains(probe) == witness.contains(probe)) }
        }
        #expect(set.count < Self.threshold)
        #expect(set.remove(1_000) == nil)
    }

    @Test("an update above the threshold replaces the equal member in place and returns it")
    func update() {
        var set = _NativeSet<Halves>((0..<(2 * Self.threshold)).map { 2 * $0 })
        #expect(set.update(with: 7) == 6)
        #expect(Array(set)[3] == 7)
        #expect(set.contains(6) && set.contains(7))
        #expect(set.update(with: 1_001) == nil)
        #expect(set.last == 1_001 && set.count == 2 * Self.threshold + 1)
        #expect(set.contains(1_000))
    }

    @Test("union, intersection and symmetric difference list this set's members, then the other's", arguments: [
        (5, 3 * threshold), (3 * threshold, 3 * threshold), (threshold + 1, 3), (0, threshold + 1),
    ])
    func algebra(sizes: (Int, Int)) {
        let left = (0..<sizes.0).map { 3 * $0 }
        let right = (0..<sizes.1).map { 2 * $0 + 1 }
        let lhs = _NativeSet<Halves>(left)
        let rhs = _NativeSet<Halves>(right)
        let leftWitness = Witness(equal: Halves.equal, members: Array(lhs))
        let rightWitness = Witness(equal: Halves.equal, members: Array(rhs))
        var union = leftWitness
        for value in rightWitness.members { _ = union.insert(value) }
        #expect(Array(lhs.union(rhs)) == union.members)
        #expect(Array(lhs.intersection(rhs)) == leftWitness.members.filter(rightWitness.contains))
        #expect(Array(lhs.symmetricDifference(rhs))
            == leftWitness.members.filter { !rightWitness.contains($0) } + rightWitness.members.filter { !leftWitness.contains($0) })
        #expect(lhs.union(rhs) == rhs.union(lhs))
        #expect(Self.hashValue(lhs.union(rhs)) == Self.hashValue(rhs.union(lhs)))
    }

    @Test("collisions preserve insertion order while the index grows, shrinks, and drops cached hashes")
    func indexTransitions() {
        let threshold = Self.threshold
        var set = _NativeSet<Colliding>(0..<threshold)
        #expect(set.hashes.isEmpty && set.slots.isEmpty)
        #expect(set.insert(threshold).inserted)
        #expect(set.hashes.count == threshold + 1)
        let firstCapacity = set.slots.count
        #expect(firstCapacity >= 2 * set.count && firstCapacity / 2 < 2 * set.count)
        let cached = set.hashes
        for member in (threshold + 1)...(firstCapacity / 2) { #expect(set.insert(member).inserted) }
        #expect(set.slots.count == 2 * firstCapacity)
        #expect(Array(set.hashes.prefix(cached.count)) == cached)
        #expect(Array(set) == Array(0...firstCapacity / 2))
        for member in threshold...firstCapacity / 2 { #expect(set.remove(member) == member) }
        #expect(set.hashes.isEmpty && set.slots.isEmpty)
        #expect(Array(set) == Array(0..<threshold))
        #expect(set.insert(-1).inserted)
        #expect(set.last == -1 && set.contains(-1))
        #expect(set.slots.count == firstCapacity)
        #expect(set.hashes.count == threshold + 1)
    }

    @Test("equality ignores order and needs every member; colliding hashes leave equality to decide", arguments: sizes)
    func equality(size: Int) {
        let members = Array(0..<size)
        let forward = _NativeSet<Colliding>(members)
        let backward = _NativeSet<Colliding>(members.reversed())
        #expect(forward == backward)
        #expect(Self.hashValue(forward) == Self.hashValue(backward))
        for probe in -1...size { #expect(forward.contains(probe) == (0..<size).contains(probe)) }
        guard size > 0 else { return }
        let replaced = _NativeSet<Colliding>(Array(members.dropLast()) + [size])
        #expect(replaced.count == forward.count)
        #expect(forward != replaced)
        var grown = forward
        #expect(grown.insert(size).inserted && !grown.insert(size).inserted)
        #expect(grown != forward)
    }
}
