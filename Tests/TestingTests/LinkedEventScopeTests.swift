import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import SwiftTLAMacros
import Testing

@Outputs enum ScopedDebugEvent: Hashable, Sendable {
    case announced(value: Int)
}

@TLAModel(outputs: ScopedDebugEvent.self)
struct ScopedDebugEmitter {
    private(set) var phase = 0
    private(set) var debug = 0

    @Action mutating func advance() throws {
        try #when(phase < 2)
        if phase == 0 {
            let bit = try #oneOf(0...1)
            debug = bit
        } else {
            outputs.announced(value: debug)
            debug = 0
        }
        phase += 1
    }
}

@TLAModel
struct ScopedDebugOwner {
    @Linked var dropped = ScopedDebugEmitter()
    @Linked var retained = ScopedDebugEmitter()
    private(set) var droppedSent = 0
    private(set) var retainedSent = 0
    private(set) var received = false

    @Action mutating func advanceDropped() throws {
        try #when(droppedSent < 2)
        try $dropped.send(.advance)
        droppedSent += 1
    }

    @Action mutating func advanceRetained() throws {
        try #when(retainedSent < 2)
        try $retained.send(.advance)
        retainedSent += 1
    }

    @Outputs(of: \Self.$dropped)
    private mutating func ignore(_ event: ScopedDebugEvent) {
        switch event {
        case .announced: break
        }
    }

    @Outputs(of: \Self.$retained)
    private mutating func receive(_ event: ScopedDebugEvent) {
        switch event {
        case .announced: received = true
        }
    }

    @Reachable var bothRequestedAndReceived: Bool {
        droppedSent == 2 && retainedSent == 2 && received
    }
}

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
            for edge in edges {
                let machine = Machine(members: edge.target.members, queues: edge.target.queues, configuration: edge.target.configuration)
                let recorded = try machine._recordedTurn(edge.action, from: source, to: edge.target)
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
