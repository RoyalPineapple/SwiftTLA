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
            let scenario = CandidateIndex.Machine.ValidationScenario.run("index", configuration: .init(
                hashes: hashes, identities: identities, linearLimit: 2),
                checking: Set(CandidateIndex.Machine.Property.allCases), deadlock: nil)
            let graph = try scenario.explore(maximumStates: 1000)
            #expect(graph.safetyViolations.isEmpty)
            let terminal = graph.transitions.keys.map(\.state).filter { $0.phase == .done }
            #expect(terminal.count == 1 && terminal.first?.kept == expected)
        }
    }

    @Test("a future representative and an incomplete hashed index are rejected")
    func rejectsIncompleteIndex() throws {
        let configuration = CandidateIndex.Configuration(hashes: [0, 0, 0], identities: [1, 2, 3], linearLimit: 2)
        let machine = try CandidateIndex.Machine.makeMachine(configuration: configuration)
        var future = machine.state
        future.kept = [3]
        let futureRepresentative = CandidateIndex.Machine._machineForRefinement(future, configuration: configuration)
        #expect(try futureRepresentative.violatedInvariants(checking: [.representativesBelongToConsideredPrefix], atLevel: 1)
            == [.representativesBelongToConsideredPrefix])
        let scenario = CandidateIndex.Machine.ValidationScenario.run("index", configuration: configuration,
            checking: Set(CandidateIndex.Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 100)
        var missing = try #require(graph.transitions.keys.map(\.state).first { $0.phase == .done })
        let occupied = try #require(missing.slots.firstIndex { $0 > 0 })
        missing.slots[occupied] = 0
        let incomplete = CandidateIndex.Machine._machineForRefinement(missing, configuration: configuration)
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
