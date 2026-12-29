@testable import SwiftTLA
import Testing

struct CandidateIndexModelTests {
    @Test("representatives match a plain set of seen identities through collisions and rebuilding")
    func checksIndex() throws {
        var generator = SeededGenerator(state: 0x6CA_0D1)
        for _ in 0..<30 {
            let identities = (0..<14).map { _ in Int.random(in: 0...9, using: &generator) }
            let hashes = identities.map { $0 % 3 - 1 }
            var seen: Set<Int> = []
            let expected = identities.enumerated().compactMap { offset, identity in seen.insert(identity).inserted ? offset + 1 : nil }
            let scenario = CheckRequest<CandidateIndex>("index", configuration: .init(
                hashes: hashes, identities: identities, linearLimit: 2),
                checking: Set(CandidateIndex.Property.allCases), deadlock: nil)
            let graph = try scenario.explore(maximumStates: 1000)
            #expect(graph.safetyViolations.isEmpty)
            let terminal = graph.transitions.keys.filter { $0.phase == .done }
            #expect(terminal.count == 1 && terminal.first?.kept == expected)
        }
    }

    @Test("a future representative and an incomplete hashed index are rejected")
    func rejectsIncompleteIndex() throws {
        let configuration = CandidateIndex.Configuration(hashes: [0, 0, 0], identities: [1, 2, 3], linearLimit: 2)
        let machine = try CandidateIndex.makeMachine(configuration: configuration)
        let futureRepresentative = machine.replacing(kept: [3])
        #expect(try futureRepresentative.violatedInvariants(checking: [.representativesBelongToConsideredPrefix], atLevel: 1)
            == [.representativesBelongToConsideredPrefix])
        let scenario = CheckRequest<CandidateIndex>("index", configuration: configuration,
            checking: Set(CandidateIndex.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 100)
        let missing = try #require(graph.transitions.keys.first { $0.phase == .done })
        let occupied = try #require(missing.slots.firstIndex { $0 > 0 })
        var missingSlots = missing.slots
        missingSlots[occupied] = 0
        let incomplete = missing.replacing(slots: missingSlots)
        #expect(try incomplete.violatedInvariants(checking: [.completedTableHasRoomAndAllEntries], atLevel: 1)
            == [.completedTableHasRoomAndAllEntries])
    }

    @Test("the model's slot computation agrees with a power-of-two mask, including negative hashes")
    func checksSlots() {
        for capacity in [8, 16, 32, 64] {
            for hash in [Int.min, -80, -1, 0, 7, 37, Int.max] {
                #expect(CandidateIndex.firstSlot(hash: hash, capacity: capacity) == hash & (capacity - 1))
            }
            for index in 0..<capacity {
                #expect(CandidateIndex.nextSlot(position: index, capacity: capacity) == (index + 1) & (capacity - 1))
            }
        }
    }
}

private extension CandidateIndex {
    func replacing(kept keptValue: [Int]? = nil, slots slotsValue: [Int]? = nil) -> Self {
        Self(hashes: hashes, identities: identities, linearLimit: linearLimit, phase: phase, consumed: consumed,
            kept: keptValue ?? kept, slots: slotsValue ?? slots, position: position, rebuilding: rebuilding)
    }
}
