@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct InjectedOneWayTests {
    private typealias Owner = InjectedOneWayOwner
    private typealias Machine = _CheckedSubject<Owner>

    private func take(_ action: Machine.Action, on machine: inout Machine) throws -> RecordedTurn {
        try machine.takeObserved(action)
    }

    private func service(_ machine: Machine) throws -> MixedService {
        let member = machine.snapshot.members.compactMap { $0.base as? MixedService }.first
        return try #require(member)
    }

    @Test("Injected and forwarded one-way sends use only the declaring service's inbox")
    func sharedInbox() throws {
        let routes = Owner._SwiftTLASystem._links
        try #require(routes.count == 1)
        let route = try #require(routes.first)
        #expect(route.role == "service")
        #expect(route.receives)
        #expect(!route.returns)
        #expect(MixedService._hasReplies)
        #expect(Owner._SwiftTLASystem.wires.count == 1)
        #expect(Machine.capacities == [2])
        #expect(_CheckedSubject<InjectedOneWayClient>.capacities.isEmpty)
        #expect(_CheckedSubject<InjectedOneWayForwarder>.capacities.isEmpty)
        try Machine.validateRoutes(routes)

        var machine = try Machine(configuredWith: .init())
        let initialService = try service(machine)
        #expect(!initialService.available)

        let direct = try take(.refreshDirect, on: &machine)
        #expect(machine.snapshot.queues.map(\.pending.count) == [1])
        let forwarded = try take(.refreshForwarded, on: &machine)
        #expect(machine.snapshot.queues.map(\.pending.count) == [2])
        let waitingService = try service(machine)
        #expect(!waitingService.available)
        let model = try machine._systemModel()
        #expect(model.direct.requested && model.forwarded.client.requested)

        let queued = direct.events.queued + forwarded.events.queued
        try #require(queued.count == 2)
        #expect(queued.map(\.receiver) == ["service", "service"])
        #expect(queued.map(\.sender) == ["self", "self"])
        #expect(queued.map(\.effect) == ["refresh", "refresh"])
        #expect(queued.map(\.arguments) == [[], []])
        #expect(queued.allSatisfy { $0.address == nil })
        #expect(machine.snapshot.queues[0].pending.allSatisfy { $0.address == nil })
        #expect(forwarded.events.pending == queued)

        var delivered: [RecordedTurn.Message] = []
        for remaining in [1, 0] {
            let action = Machine.Action.deliver_self__send_service
            let call = try machine.formalCall(for: action)
            #expect(call.name == "deliver_self__send_service")
            let turn = try take(action, on: &machine)
            delivered += turn.events.delivered
            #expect(turn.events.queued.isEmpty)
            #expect(machine.snapshot.queues.map(\.pending.count) == [remaining])
            let deliveredService = try service(machine)
            #expect(deliveredService.available)
        }
        #expect(delivered == queued)
        let canDeliver = try machine.isEnabled(.deliver_self__send_service)
        #expect(!canDeliver)
    }
}
