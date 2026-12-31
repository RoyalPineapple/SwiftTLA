@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct InjectedLinksTests {
    @Test("An owned client's door stays bound to its id after an earlier key appears")
    func ownedCopyCaller() async throws {
        let late = MemberID<ChimeShop>(number: 42)
        let early = MemberID<ChimeShop>(number: 2)
        var machine = try _CheckedSubject<ChimeCopies>(configuredWith: .init())
        try machine.step(.add(id: late))
        try machine.step(.add(id: early))
        try machine.step(.ring(id: late))
        try machine.step(.ring(id: early))
        let pending = try machine._systemModel()
        #expect(pending.callers[late]?.client.rang == true)
        #expect(pending.callers[early]?.client.rang == true)

        let report = try await #check(ChimeCopies.self, copies: [\.callers: 2])
        #expect(report.claims["both"] == .reached)
        let witness = try #require(report.witnesses["both"])
        let requests = witness.steps.compactMap(\.turn).flatMap(\.events.queued).filter { $0.receiver == "chime" }
        #expect(requests.map(\.effect) == ["ring", "ring"])
        #expect(requests.allSatisfy { $0.address == nil })
        #expect(report.replayedLinkedWitnesses == true)
    }

    @Test("Direct and forwarded references send to one instance without a forwarding delivery")
    func forwarded() async throws {
        let report = try await #check(ChimeOwner.self)
        #expect(report.claims["both"] == .reached)
        #expect(report.linkedRoles?.map(\.name) == ["chime"])
        #expect(_CheckedSubject<ChimeOwner>.capacities == [2, 2])
        #expect(_CheckedSubject<ChimeShop>.capacities.isEmpty)
        #expect(_CheckedSubject<ChimeClient>.capacities.isEmpty)
        let witness = try #require(report.witnesses["both"])
        #expect(witness.steps.count == 7)
        let turns = witness.steps.compactMap(\.turn)
        let delivered = turns.flatMap(\.events.delivered)
        #expect(turns.allSatisfy { $0.events.delivered.count <= 1 })
        #expect(delivered.count == 4)

        // The two requests and the two replies each use a capacity-two FIFO.
        // Each reply needs its corresponding service turn. With two requests,
        // either both are served before any reply, or the first reply arrives
        // before the second service turn. Both preserve capacity and FIFO order.
        let legalOrders = [
            ["self", "self", "chime", "chime"],
            ["self", "chime", "self", "chime"]
        ]
        #expect(legalOrders.contains(delivered.map(\.sender)))

        let requests = delivered.filter { $0.sender == "self" }
        #expect(requests.map(\.receiver) == ["chime", "chime"])
        #expect(requests.map(\.effect) == ["ring", "ring"])
        #expect(requests.map(\.arguments) == [[], []])

        let replies = delivered.filter { $0.sender == "chime" }
        #expect(replies.map(\.receiver) == ["self", "self"])
        #expect(replies.map(\.effect) == ["counted", "counted"])
        #expect(replies.map(\.arguments) == [[.int(1)], [.int(2)]])
        #expect(delivered.allSatisfy { $0.address == nil })

        let queued = turns.flatMap(\.events.queued)
        #expect(queued.count == 4)
        #expect(queued.filter { $0.sender == "self" } == requests)
        #expect(queued.filter { $0.sender == "chime" } == replies)
        #expect(report.replayedLinkedWitnesses == true)
    }

    @Test("A client with an unsupplied service cannot start on its own")
    func unbound() {
        #expect(throws: ModelCompositionError.self) { try _CheckedSubject<ChimeClient>.initialMachines() }
    }
}
