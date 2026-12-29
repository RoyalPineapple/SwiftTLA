@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct LinkedCopiesTests {
    typealias Machine = LinkedHub.Interleaving

    @Test("One absent state or two light states times two inbox and two outbox states per id")
    func independentQueues() throws {
        for count in [1, 2] {
            let report = try CheckRequest<Machine>("linked", checking: Set(Machine.Property.allCases), deadlock: nil,
                starts: { _ in try Machine.initialMachines(copies: ["lights": count]) })
                .checkReport(maximumStates: 200)
            guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
            #expect(graph.states.count == (count == 1 ? 9 : 81))
            // One pair, eight removals, four sends, two accepted inputs and four replies.
            let edges = graph.transitions.values.reduce(0) { $0 + $1.count }
            #expect(edges == (count == 1 ? 19 : 342))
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
        #expect(machine.snapshot.queues.map(\.pending.count) == [0, 0, 1, 1])
        try machine.step(machine.wires[2].delivery)
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 0, 0, 1])
        // A full first outbox cannot prevent the second copy from publishing.
        var other = machine
        try other.step(other.wires[3].delivery)
        #expect(other.snapshot.queues.map(\.pending.count) == [1, 1, 0, 0])
        try other.step(other.wires[1].delivery)
        #expect(try other._liveState.lit == [second])
        #expect(other.snapshot.queues.map(\.pending.count) == [1, 0, 0, 0])

        try machine.step(.unpair(id: first))
        #expect(machine.snapshot.queues.map(\.pending.count) == [0, 1])
        try machine.send(.pair(id: first))
        #expect(try machine._liveState.lit == [second])
        #expect(try machine.isIdle)
    }

    @Test("The root drains every live copy and parks again after removing a copy")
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

extension LinkedCopiesTests {
    @Test("A refused front fails even when a sibling can take its message")
    func refusedFront() throws {
        var machine = try LinkedLamps.Interleaving.makeMachine()
        let first = MemberID<Lamp>(), second = MemberID<Lamp>()
        try machine.send(.light(id: second))
        try machine.step(.light(id: second))
        try machine.step(.light(id: second))
        try machine.step(.light(id: first))
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 2])
        #expect(try machine._liveState.waiting)
        #expect(try machine._liveState.$lamps[second]?.member.lit == true)
        #expect(try machine.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 0) == [.NoUnacceptedMessage])
        try machine.step(.replace(id: second))
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 0])
        #expect(try machine.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 0).isEmpty)
    }

    @Test("A reassigned dictionary keeps the sending owner separate from the destination copy")
    func reassignedSender() throws {
        let id = MemberID<HubLight>(number: 1)
        let copies = LinkedCopies([id: HubLight()], role: "lights")
        let door = try #require(copies._assigned(to: "lamps")[id])
        #expect(door.role == "lamps")
        let log = _AuthoredEffectLog()
        try _AuthoredEffectLog.$current.withValue(log) {
            _enterOwned("hub")
            defer { _leaveOwned() }
            try door.send(.toggle)
        }
        let requests = log.takeRequests()
        #expect(requests.map { Array($0.owner) } == [["hub"]])
        #expect(requests.map(\.output.baseName) == ["_send_lamps"])
        #expect(requests.map(\.output.copyNumber) == [1])
        #expect(requests.allSatisfy { $0.callerCopy == nil })
    }
}
