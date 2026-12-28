@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct LinkedEventScopeTests {
    private typealias Machine = ScopedDebugOwner.Machine

    private struct Edge: Hashable {
        let source: SystemSnapshot
        let action: Machine.Action
        let target: SystemSnapshot
    }

    private func projectedEdges(_ graph: ReachabilityGraph<Machine>, plan: LinkedSearch) throws -> Set<Edge> {
        var result: Set<Edge> = []
        for (source, edges) in graph.transitions {
            let from = try plan.key(source)
            for edge in edges {
                result.insert(.init(source: from, action: edge.action, target: try plan.key(edge.target)))
            }
        }
        return result
    }

    @Test("Dropping an event can merge private debug states while a queued payload remains distinct")
    func separateEventScopes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let goal = try #require(Machine.Property.allCases.first { Machine.formalPropertyNames[$0] == "bothRequestedAndReceived" })
        let selected: Set<Machine.Property> = [goal]
        let indices = Set(Machine.Property.allCases.enumerated().compactMap { selected.contains($0.element) ? $0.offset : nil })
        let nodes = try root.topology(starts.map(\.snapshot), selection: indices, prefix: "")
        let plan = try LinkedSearch(nodes, storage: storage)
        #expect(plan.analyses == 1 && plan.discoveryStates == 4)
        #expect(plan.roles.map(\.name) == ["dropped", "retained"])
        #expect(plan.roles.map(\.operations) == [["advance"], ["advance"]])
        #expect(plan.roles.map(\.states) == [4, 4])
        #expect(plan.roles.map(\.classes) == [3, 4])
        #expect(plan.roles.first?.fallback == nil)
        #expect(plan.roles.last?.fallback == "no equivalent states")
        #expect(plan.roles.map(\.producers) == [["self.advanceDropped"], ["self.advanceRetained"]])
        let receipts = plan.roles.compactMap(\.reduction)
        try #require(receipts.count == 2)
        #expect(receipts.filter { $0.partitioned }.count == 2)
        #expect(receipts.filter { $0.built }.count == 1)

        let request = CheckRequest<Machine>("ScopedDebugOwner", checking: selected, deadlock: nil)
        let concrete = try request.checkReport(maximumStates: 500)
        let reduced = try request.checkReport(initial: starts, maximumStates: 500, plan: plan)
        guard case .exhausted(let full) = concrete.outcome,
              case .exhausted(let small) = reduced.outcome else {
            Issue.record("Both concrete and projected searches must exhaust")
            return
        }
        #expect(concrete.propertyResults[goal]?.observed == .satisfied)
        #expect(reduced.propertyResults[goal]?.observed == .satisfied)
        #expect(small.states.count < full.states.count)
        let concreteKeys = try Set(full.states.map(plan.key))
        let reducedKeys = try Set(small.states.map(plan.key))
        #expect(concreteKeys == reducedKeys)
        let fullEdges = try projectedEdges(full, plan: plan)
        let reducedEdges = try projectedEdges(small, plan: plan)
        #expect(fullEdges == reducedEdges)

        // Real delivery turns must show the queued event at the retained owner,
        // with both possible payloads, and no queued or delivered dropped event.
        var queued: Set<TLAValue> = []
        var delivered: Set<TLAValue> = []
        for (source, edges) in full.transitions {
            let machine = Machine(members: source.members, queues: source.queues, configuration: source.configuration)
            let bindings = try machine.observedTurns()
            try #require(bindings.count == edges.count)
            for (step, edge) in zip(bindings, edges) {
                try #require(step.action == edge.action && step.machine.snapshot == edge.target)
                let recorded = try machine._recordedTurn(step.action, from: source, to: step.machine.snapshot,
                                                        receipt: step.receipt)
                let turn = try #require(recorded)
                for message in turn.events.queued + turn.events.delivered where message.effect == "announced" {
                    #expect(message.sender == "retained" && message.receiver == "self")
                }
                for message in turn.events.queued where message.effect == "announced" {
                    queued.formUnion(message.arguments)
                }
                for message in turn.events.delivered where message.effect == "announced" {
                    delivered.formUnion(message.arguments)
                }
            }
        }
        #expect(queued == [.int(0), .int(1)])
        #expect(delivered == [.int(0), .int(1)])
    }
}
