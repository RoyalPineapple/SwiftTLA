import SwiftTLA
import SwiftTLAMacros

/// Keeps the first occurrence of each distinct candidate value while a generated action produces its results.
///
/// ## Why this matters
///
/// An action can have several alternatives, such as a `#oneOf` choice. Different alternatives can produce the same next state.
/// The generated action must retain a single copy of that next state. The order of first occurrence determines the order of the retained results.
///
/// For example, candidates with identities `[4, 7, 4, 9]` give representatives at positions `[1, 2, 4]`.
/// Two candidates can have the same hash and different identities, so a hash match is only a reason to compare their actual values.
///
/// ## Representation
///
/// The configuration supplies `hashes` and `identities` in candidate order. Equal identities must have equal hashes.
/// `kept` holds the one-based source positions of the first representatives. `consumed` counts the candidates already considered.
/// The actual typed values stay in the host index in `CandidateIndexPolicy.swift`.
///
/// A small number of candidates uses a linear scan. The first candidate can stay unhashed until another candidate requires comparison.
/// When `kept` grows beyond `linearLimit`, the model uses an open-addressed table of slots.
/// Each slot holds the one-based position in `kept`, or zero for an empty slot. The slot array itself uses zero-based indexes.
///
/// Open addressing means that each hash suggests a starting slot in one array. `firstSlot` maps the hash into the valid range, including negative hashes.
/// If the slot contains another candidate, `nextSlot` advances one position and returns to zero at the end of the array.
/// A free slot ends the lookup. A matching hash asks the host for equality before it accepts a match.
///
/// ## Search and insertion
///
/// `begin` selects the operation for the next candidate. `scan` compares entries in a small linear index, and `probe` reads the slots of a larger index.
/// A match consumes the input without adding a representative. If no match exists, `append` adds the next representative.
/// The model stays below the load limit by rebuilding the slots when necessary.
/// `rebuild` allocates a larger table. `place` inserts each representative in its new slot with its existing hash.
/// This operation does not require the host to hash the value again.
///
/// `CheckerRun.swift` also uses the slot, occupancy, hash-match, load and reusable-probe helpers for its visited-state table.
/// Its values stay in storage pages. The visited-state table has its own three-quarters load threshold and uses `-1` as its empty ID.
/// The adapter adds one to that ID for the model's zero-empty-slot convention. The candidate index itself uses a one-half load threshold.
///
/// ## What the invariants check
///
/// Representatives have different identities and appear in input order. Every consumed value has a representative from its first occurrence.
/// Loaded slots have unique representatives, and the same probing order reaches each retained representative from its hash.
/// The final index must include every input value's representative. `terminates` requires the finite input scan to finish under `@Fair`.
@Fair
@TLAModel
package struct CandidateIndex {
    package enum Phase: String, CaseIterable, Sendable {
        case start, scan, probe, append, rebuild, place, done
    }

    let hashes: [Int]
    let identities: [Int]
    let linearLimit: Int
    private(set) var phase: Phase = .start
    /// Number of source candidates already considered.
    private(set) var consumed: Int = 0
    /// The source position of each first representative, in insertion order, starting at one.
    private(set) var kept: [Int] = []
    /// A slot holds the position in kept plus one, or zero when free.
    private(set) var slots: [Int] = []
    private(set) var position: Int = 0
    private(set) var rebuilding: Int = 0

    @Assumption var validConfiguration: Bool {
        hashes.count == identities.count && linearLimit > 0
            && (0..<hashes.count).allSatisfy { left in
                (0..<hashes.count).allSatisfy { right in identities[left] != identities[right] || hashes[left] == hashes[right] }
            }
    }

    static func keepsUnhashed(hasUnhashed: Bool, hashedCount: Int) -> Bool {
        !hasUnhashed && hashedCount == 0
    }
    static func usesSlots(candidateCount: Int, linearLimit: Int) -> Bool { candidateCount > linearLimit }
    static func exceedsLoad(candidateCount: Int, limit: Int) -> Bool { candidateCount > limit }
    static func canReuseProbe(sameTable: Bool, slotOccupied: Bool) -> Bool { sameTable && !slotOccupied }
    static func grows(candidateCount: Int, capacity: Int) -> Bool {
        exceedsLoad(candidateCount: candidateCount, limit: capacity / 2)
    }
    static func startingCapacity(existing: Int, linearLimit: Int) -> Int {
        existing > linearLimit * 4 ? existing : linearLimit * 4
    }
    static func capacityFor(candidateCount: Int, from capacity: Int) -> Int {
        grows(candidateCount: candidateCount, capacity: capacity)
            ? capacityFor(candidateCount: candidateCount, from: capacity * 2) : capacity
    }
    static func firstSlot(hash: Int, capacity: Int) -> Int {
        let residue = hash % capacity
        return residue < 0 ? residue + capacity : residue
    }
    static func nextSlot(position: Int, capacity: Int) -> Int {
        position + 1 == capacity ? 0 : position + 1
    }
    static func occupied(_ slot: Int) -> Bool { slot != 0 }
    static func compares(storedHash: Int, hash: Int) -> Bool { storedHash == hash }

    @Action mutating func begin() throws {
        try #when(phase == .start)
        if consumed == hashes.count {
            phase = .done
        } else if Self.keepsUnhashed(hasUnhashed: false, hashedCount: kept.count) {
            position = 0
            phase = .append
        } else if slots.isEmpty {
            position = 0
            phase = .scan
        } else {
            position = Self.firstSlot(hash: hashes[consumed], capacity: slots.count)
            phase = .probe
        }
    }

    func matches(_ member: Int) -> Bool {
        Self.compares(storedHash: hashes[kept[member - 1] - 1], hash: hashes[consumed])
            && identities[kept[member - 1] - 1] == identities[consumed]
    }

    @Action mutating func scan() throws {
        try #when(phase == .scan)
        if position == kept.count {
            phase = .append
        } else if matches(position + 1) {
            consumed += 1
            phase = .start
        } else {
            position += 1
        }
    }

    @Action mutating func probe() throws {
        try #when(phase == .probe)
        if !Self.occupied(slots[position]) {
            phase = .append
        } else if matches(slots[position]) {
            consumed += 1
            phase = .start
        } else {
            position = Self.nextSlot(position: position, capacity: slots.count)
        }
    }

    @Action mutating func append() throws {
        try #when(phase == .append)
        kept.append(consumed + 1)
        if slots.isEmpty {
            if Self.usesSlots(candidateCount: kept.count, linearLimit: linearLimit) {
                phase = .rebuild
            } else {
                consumed += 1
                phase = .start
            }
        } else if Self.grows(candidateCount: kept.count, capacity: slots.count) {
            phase = .rebuild
        } else {
            slots[position] = kept.count
            consumed += 1
            phase = .start
        }
    }

    @Action mutating func rebuild() throws {
        try #when(phase == .rebuild)
        let capacity = Self.capacityFor(candidateCount: kept.count,
            from: Self.startingCapacity(existing: slots.count, linearLimit: linearLimit))
        slots = Array(repeating: 0, count: capacity)
        rebuilding = 1
        position = Self.firstSlot(hash: hashes[kept[0] - 1], capacity: capacity)
        phase = .place
    }

    @Action mutating func place() throws {
        try #when(phase == .place)
        if Self.occupied(slots[position]) {
            position = Self.nextSlot(position: position, capacity: slots.count)
        } else {
            slots[position] = rebuilding
            if rebuilding == kept.count {
                consumed += 1
                phase = .start
            } else {
                rebuilding += 1
                position = Self.firstSlot(hash: hashes[kept[rebuilding - 1] - 1], capacity: slots.count)
            }
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(phase == .done) }

    @Invariant var representativesAreUnique: Bool {
        (0..<kept.count).allSatisfy { member in
            let representative: Int = kept[member]
            return representative >= 1 && representative <= hashes.count
                && (0..<member).allSatisfy { earlier in
                    kept[earlier] < representative && identities[kept[earlier] - 1] != identities[representative - 1]
                }
        }
    }
    @Invariant var representativesBelongToConsideredPrefix: Bool {
        consumed >= 0 && consumed <= hashes.count && kept.allSatisfy { member in
            member <= consumed || ((phase == .rebuild || phase == .place) && member == consumed + 1)
        }
    }
    @Invariant var everyConsideredValueIsKept: Bool {
        (0..<consumed).allSatisfy { source in
            kept.contains { representative in
                representative <= source + 1 && identities[representative - 1] == identities[source]
            }
        }
    }
    @Invariant var completedIndexHasEveryValue: Bool { phase != .done || consumed == hashes.count }
    @Invariant var occupiedSlotsAreUnique: Bool {
        slots.allSatisfy { slot in slot >= 0 && slot <= kept.count }
            && (1..<kept.count + 1).allSatisfy { member in slots.filter { slot in slot == member }.count <= 1 }
            && ((phase != .start && phase != .done) || slots.isEmpty || slots.filter { slot in slot > 0 }.count == kept.count)
    }
    @Invariant var completedTableHasRoomAndAllEntries: Bool {
        (phase != .done && phase != .start) || (kept.count <= linearLimit ? slots.isEmpty
            : slots.count >= 2 * kept.count && (1..<kept.count + 1).allSatisfy { member in slots.contains(member) })
    }
    func reachesSlot(member: Int, position: Int, remaining: Int) -> Bool {
        remaining > 0 && Self.occupied(slots[position]) && (slots[position] == member
            || reachesSlot(member: member, position: Self.nextSlot(position: position, capacity: slots.count), remaining: remaining - 1))
    }

    @Invariant var keptCandidatesHaveReachableSlots: Bool {
        (phase != .start && phase != .done) || slots.isEmpty || (1..<kept.count + 1).allSatisfy { member in
            reachesSlot(member: member, position: Self.firstSlot(hash: hashes[kept[member - 1] - 1], capacity: slots.count),
                        remaining: slots.count)
        }
    }
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
