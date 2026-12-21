@testable import SwiftTLA
import Testing

struct BlockedWarehouseTests {
    @Test("Safety holds although the delivered warehouse result can never be committed")
    func blockedResume() throws {
        typealias Machine = BlockedWarehouseStore.Machine
        let start = try Machine.makeMachine()
        let claims: Set<Machine.Property> = [
            .noDoubleAllocation, .successRequiresAnswer, .exactlyOneAfterBothAnswers,
            .completed, .checkoutWins, .warehouseWins
        ]
        // Exhaust the concrete checker graph so a deadlock cannot hide a reachable winner.
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 64,
            checking: .init(properties: claims, checkDeadlock: true, stateComparison: .exact))
        #expect(graph.initialStates == [start.snapshot])
        #expect(graph.stateCount > 1 && graph.edgeCount > 0)
        #expect(Set(graph.safetyViolations.values.flatMap { $0 }) == [.deadlock])
        #expect(graph.reachabilityResults[.checkoutWins] == .unreachable)
        #expect(graph.reachabilityResults[.warehouseWins] == .unreachable)
        #expect(graph.temporalResults[.completed]?.status == .violated)
        try #require(!graph.deadlockedStates.isEmpty)

        var warehouseResults = Set<Bool>()
        for stopped in graph.deadlockedStates {
            var machine = start
            var returns: [RecordedTurn.Message] = []
            for edge in try graph.trace(to: stopped).dropFirst() {
                let action = try #require(edge.action)
                let before = machine.snapshot
                try machine.step(action)
                try #require(machine.snapshot == edge.state)
                let turn = try #require(try machine._recordedTurn(action, from: before, to: machine.snapshot))
                returns += turn.events.delivered.filter { $0.sender == "inventory" && $0.receiver == "warehouse" }
            }
            #expect(machine.snapshot == stopped)
            #expect(machine.snapshot.queues.allSatisfy(\.isEmpty))
            let model = try machine._systemModel()
            #expect(model.checkout.answered)
            #expect(!model.warehouse.answered && !model.warehouse.removed)
            try #require(returns.count == 1)
            let reply = returns[0]
            #expect(reply.effect == "_return_remove")
            #expect(reply.address?.caller == "warehouse")
            guard reply.arguments.count == 1, case .bool(let result) = reply.arguments[0] else {
                Issue.record("Expected the actual Bool result delivered by Inventory")
                return
            }
            #expect(result != model.checkout.reserved)
            warehouseResults.insert(result)
        }
        // Both allocation orders deliver the real result; neither permits Warehouse to finish.
        #expect(warehouseResults == [true, false])
    }
}
