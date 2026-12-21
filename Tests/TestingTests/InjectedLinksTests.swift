import SwiftTLA
import SwiftTLATesting
import Testing

struct InjectedLinksTests {
    @Test("Direct and forwarded references send to one instance without a forwarding delivery")
    func forwarded() async throws {
        let report = try await #check(ChimeOwner.self)
        #expect(report.claims["both"] == .reached)
        #expect(report.linkedRoles?.map(\.name) == ["chime"])
        #expect(ChimeOwner.Machine.capacities == [2, 2])
        #expect(ChimeShop.Machine.capacities.isEmpty)
        #expect(ChimeClient.Machine.capacities.isEmpty)
        let witness = try #require(report.witnesses["both"])
        #expect(witness.steps.count == 7)
        #expect(witness.steps.compactMap { $0.turn?.events.delivered.first?.sender } == ["self", "self", "chime", "chime"])
        #expect(report.replayedLinkedWitnesses == true)
    }

    @Test("A client with an unsupplied service cannot start on its own")
    func unbound() {
        #expect(throws: SystemMachineError.self) { try ChimeClient.Machine.initialMachines() }
    }
}
