@testable import SwiftTLA
import Testing

struct LinkedCopiesTests {
    typealias Machine = LinkedHub.Machine

    @Test("One absent state or two light states times two inbox and two outbox states per id")
    func independentQueues() throws {
        for count in [1, 2] {
            let report = try CheckRequest<Machine>("linked", checking: Set(Machine.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try Machine.initialMachines(copies: ["lights": count]), failures: []) })
                .checkReport(maximumStates: 200)
            guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
            #expect(graph.states.count == (count == 1 ? 9 : 81))
        }
    }

    @Test("Removing a lower id drops its reply and keeps another inbox")
    func removal() throws {
        var machine = try Machine.makeMachine()
        let first = MemberID<HubLight>(), second = MemberID<HubLight>()
        try machine.step(.pair(id: second))
        try machine.step(.toggle(id: second))
        try machine.step(.pair(id: first))
        try machine.step(.toggle(id: first))
        #expect(machine.layout.runners.map(\.steps) == [[3], [4]])
        #expect(machine.snapshot.queues.map(\.count) == [0, 0, 1, 1])
        try machine.step(machine.wires[2].delivery)
        #expect(machine.snapshot.queues.map(\.count) == [1, 0, 0, 1])
        try machine.step(.unpair(id: first))
        #expect(machine.snapshot.queues.map(\.count) == [0, 1])
        try machine.send(.pair(id: first))
        #expect(try machine._liveState.lit == [second])
        #expect(try machine.isIdle)
    }

    @Test("Each linked copy drains on its own actor")
    func actors() async throws {
        let actor = try await Machine.Actor()
        let first = MemberID<HubLight>(), second = MemberID<HubLight>()
        try await actor.send(.pair(id: first))
        try await actor.send(.pair(id: second))
        try await actor.send(.toggle(id: first))
        try await actor.send(.toggle(id: second))
        try await actor.settle()
        #expect(try await actor.model.lit == [first, second])
        try await actor.send(.unpair(id: first))
        try await actor.send(.toggle(id: second))
        try await actor.settle()
        #expect(try await actor.model.lit.isEmpty)
    }
}
