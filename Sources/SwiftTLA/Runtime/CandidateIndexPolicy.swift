/// The ABI-visible boundary used by specialized collection and successor code to query the generated index model.
@usableFromInline
package enum _CandidateIndexPolicy {
    @usableFromInline package static func keepsUnhashed(hasUnhashed: Bool, hashedCount: Int) -> Bool {
        CandidateIndex.keepsUnhashed(hasUnhashed: hasUnhashed, hashedCount: hashedCount)
    }

    @usableFromInline package static func usesSlots(candidateCount: Int, linearLimit: Int) -> Bool {
        CandidateIndex.usesSlots(candidateCount: candidateCount, linearLimit: linearLimit)
    }

    @usableFromInline package static func grows(candidateCount: Int, capacity: Int) -> Bool {
        CandidateIndex.grows(candidateCount: candidateCount, capacity: capacity)
    }

    @usableFromInline package static func startingCapacity(existing: Int, linearLimit: Int) -> Int {
        CandidateIndex.startingCapacity(existing: existing, linearLimit: linearLimit)
    }

    @usableFromInline package static func capacityFor(candidateCount: Int, from capacity: Int) -> Int {
        CandidateIndex.capacityFor(candidateCount: candidateCount, from: capacity)
    }

    @usableFromInline package static func firstSlot(hash: Int, capacity: Int) -> Int {
        CandidateIndex.firstSlot(hash: hash, capacity: capacity)
    }

    @usableFromInline package static func nextSlot(position: Int, capacity: Int) -> Int {
        CandidateIndex.nextSlot(position: position, capacity: capacity)
    }

    @usableFromInline package static func occupied(_ slot: Int) -> Bool { CandidateIndex.occupied(slot) }

    @usableFromInline package static func compares(storedHash: Int, hash: Int) -> Bool {
        CandidateIndex.compares(storedHash: storedHash, hash: hash)
    }
}
