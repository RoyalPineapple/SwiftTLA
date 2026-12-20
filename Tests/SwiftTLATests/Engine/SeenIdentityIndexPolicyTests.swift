@testable import SwiftTLA
import Testing

struct SeenIdentityIndexPolicyTests {
    @Test("The shared probing rule preserves the visited table's power-of-two indexing and sentinel")
    func slotsAgreeWithThePriorBitMask() {
        let hashes = [Int.min, Int.min + 1, -32_769, -16_384, -1, 0, 1, 16_383, 16_384, Int.max]
        for capacity in [16_384, 32_768, 65_536] {
            for hash in hashes {
                let slot = CandidateIndex.firstSlot(hash: hash, capacity: capacity)
                #expect(slot == hash & (capacity - 1))
                #expect(CandidateIndex.nextSlot(position: slot, capacity: capacity) == (slot + 1) & (capacity - 1))
            }
        }
        for id in [-1, 0, 1, 16_383] {
            #expect(CandidateIndex.occupied(id + 1) == (id >= 0))
        }
    }

    @Test("The visited table preserves its three-quarters load and reuses only a still-free probe")
    func loadAndCachedProbeRules() {
        for capacity in [16_384, 32_768, 65_536] {
            let limit = capacity - capacity / 4
            #expect(!CandidateIndex.exceedsLoad(candidateCount: limit, limit: limit))
            #expect(CandidateIndex.exceedsLoad(candidateCount: limit + 1, limit: limit))
        }
        for same in [false, true] {
            for occupied in [false, true] {
                #expect(CandidateIndex.canReuseProbe(sameTable: same, slotOccupied: occupied) == (same && !occupied))
            }
        }
    }

}
