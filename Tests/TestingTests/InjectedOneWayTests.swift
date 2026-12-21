@testable import SwiftTLA
import Testing

struct InjectedOneWayTests {
    @Test("Injected and forwarded one-way sends use only the declaring service's inbox")
    func sharedInbox() throws {
        typealias Owner = InjectedOneWayOwner
        typealias Machine = Owner.Machine
        let routes = Owner._SwiftTLASystem._links
        try #require(routes.count == 1)
        let route = try #require(routes.first)
        #expect(route.role == "service")
        #expect(route.receives)
        #expect(!route.returns)
        #expect(MixedService.Machine._hasReplies)
        #expect(Owner._SwiftTLASystem.wires.count == 1)
        #expect(Machine.capacities == [2])
        #expect(InjectedOneWayClient.Machine.capacities.isEmpty)
        #expect(InjectedOneWayForwarder.Machine.capacities.isEmpty)
        try Machine.validateRoutes(routes)

        var machine = try Machine.makeMachine()
        func take(_ action: Machine.Action) throws -> RecordedTurn {
            let before = machine.snapshot
            try machine.step(action)
            return try #require(try machine._recordedTurn(action, from: before, to: machine.snapshot))
        }
        func service() throws -> MixedService.Machine {
            try #require(machine.snapshot.members.compactMap { $0.base as? MixedService.Machine }.first)
        }
        #expect(try !service().state.available)

        let direct = try take(.refreshDirect)
        #expect(machine.snapshot.queues.map(\.count) == [1])
        let forwarded = try take(.refreshForwarded)
        #expect(machine.snapshot.queues.map(\.count) == [2])
        #expect(try !service().state.available)
        let model = try machine._systemModel()
        #expect(model.direct.requested && model.forwarded.client.requested)

        let queued = direct.events.queued + forwarded.events.queued
        try #require(queued.count == 2)
        #expect(queued.map(\.receiver) == ["service", "service"])
        #expect(queued.map(\.sender) == ["self", "self"])
        #expect(queued.map(\.effect) == ["refresh", "refresh"])
        #expect(queued.map(\.arguments) == [[], []])
        #expect(queued.allSatisfy { $0.address == nil })
        #expect(machine.snapshot.queues[0].allSatisfy { $0.address == nil })
        #expect(forwarded.events.pending == queued)

        var delivered: [RecordedTurn.Message] = []
        for remaining in [1, 0] {
            let action = Machine.Action.deliver_self__send_service
            #expect(try machine.formalCall(for: action).name == "deliver_self__send_service")
            let turn = try take(action)
            delivered += turn.events.delivered
            #expect(turn.events.queued.isEmpty)
            #expect(machine.snapshot.queues.map(\.count) == [remaining])
            #expect(try service().state.available)
        }
        #expect(delivered == queued)
        #expect(try !machine.isEnabled(.deliver_self__send_service))
    }
}
