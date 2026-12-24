@testable import CheckFixtures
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
        #expect(graph.searchIdentity == .fullSnapshot && graph.stateComparison == .exact)
        // DirectedStore.graph has 31 states and 44 edges. Removing the seven states
        // where Warehouse has resumed also removes their twelve incident edges.
        #expect(graph.stateCount == 24)
        #expect(graph.edgeCount == 32)
        #expect(Set(graph.safetyViolations.values.flatMap { $0 }) == [.deadlock])
        #expect(graph.reachabilityResults[.checkoutWins] == .unreachable)
        #expect(graph.reachabilityResults[.warehouseWins] == .unreachable)
        #expect(graph.temporalResults[.completed]?.status == .violated)
        try #require(graph.deadlockedStates.count == 2)
        #expect(Set(graph.safetyViolations.keys) == graph.deadlockedStates)

        var warehouseResults = Set<Bool>()
        for stopped in graph.deadlockedStates {
            var machine = start
            var returns: [RecordedTurn.Message] = []
            let trace = try graph.trace(to: stopped)
            // Start, enqueue/serve/return for each caller, and Checkout's resume.
            try #require(trace.count == 8)
            for edge in trace.dropFirst() {
                let action = try #require(edge.action)
                let before = machine.snapshot
                try machine.step(action)
                try #require(machine.snapshot == edge.state)
                let recorded = try machine._recordedTurn(action, from: before, to: machine.snapshot)
                let turn = try #require(recorded)
                returns += turn.events.delivered.filter { $0.sender == "inventory" && $0.receiver == "warehouse" }
            }
            #expect(machine.snapshot == stopped)
            let drained = machine.snapshot.queues.allSatisfy(\.isEmpty)
            #expect(drained)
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
