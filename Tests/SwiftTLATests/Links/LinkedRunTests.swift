@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

@Suite("Public linked execution", .timeLimit(.minutes(1)))
struct LinkedRunTests {
    private typealias Hub = _CheckedSubject<LinkedHub>

    @Test func aFullMailboxBlocksOnlyUntilItsHeadMoves() throws {
        let id = MemberID<HubLight>()
        var hub = try Hub(configuredWith: .init())
        try hub.step(.pair(id: id))
        let receive = try #require(hub.wires.first { $0.carried != nil }?.delivery)
        let publish = try #require(hub.wires.first { $0.carried == nil }?.delivery)

        try hub.step(.toggle(id: id))
        let full = hub.snapshot
        #expect(try !hub.isEnabled(.toggle(id: id)))
        #expect(hub.snapshot == full)
        try hub.step(receive)
        try hub.step(.toggle(id: id))

        // One reply in the outbox and one request in the inbox. Delivery
        // cannot credit a later removal before publishing its own reply.
        let blocked = hub.snapshot
        #expect(blocked.queues.map(\.pending.count) == [1, 1])
        #expect(try !hub.isEnabled(receive))
        var rejected = 0
        try hub.visitOutcomes(for: receive) { outcome in
            if case .capacityRejected(let action) = outcome {
                #expect(action == receive)
                rejected += 1
            }
            return true
        }
        #expect(rejected == 1)
        let models = hub.snapshot.models
        let plan = hub.shape(for: models.members)
        let head = try #require(plan.wires.firstIndex { $0.delivery == receive })
        var observed: [Int: Hub.Front] = [:]
        let idle = try hub.idle(models, on: plan) { observed[$0] = $1 }
        #expect(!idle && observed[head] == .noRoom)
        #expect(try !hub.refusesAFront(from: models, on: plan, checked: observed))
        #expect(try hub.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 0).isEmpty)
        #expect(hub.snapshot == blocked)
        try hub.step(publish)
        #expect(try hub._liveState.lit == [id])
        try hub.step(receive)
        try hub.step(publish)
        #expect(try hub._liveState.lit.isEmpty)
        #expect(try hub.isIdle)
    }

    @Test("A holder's value is delivered even when its receiver has no external candidate for it")
    func selectedBinding() throws {
        let summer = try HeldSummer(configuredWith: .init())
        let sent = HeldSummer.Action.sum(values: [2, 5])
        #expect(try !summer.actionCandidates().contains(sent))
        let input = try #require(HeldSummer._stepInput(sent))
        #expect(HeldSummer._stepInput(.add) == nil)
        var accepted: [[Int]] = []
        var inbox = SwiftTLA.Mailbox<Driver<HeldSummer>.Request>(capacity: 3)
        inbox.append(.init(ticket: nil, input: input))
        let second = HeldSummer.Action.sum(values: [7])
        let next = try #require(HeldSummer._stepInput(second))
        inbox.append(.init(ticket: nil, input: next))
        let outbox = SwiftTLA.Mailbox<Driver<HeldSummer>.Publication>(capacity: 1)
        let driver = Driver(receiver: summer, inbox: inbox, outbox: outbox, offers: [], tickets: [])
        var decoded: [HeldSummer.Action] = []
        func decode(_ input: HeldSummer.StepInput) -> HeldSummer.Action {
            let action = HeldSummer._deliveryOperation(input).action
            decoded.append(action)
            return action
        }
        try driver.visitDelivery(summer, box: 0, demand: .delivery, services: nil,
            action: decode, returnPath: ({ 0 }, LinkedLeases()),
            replacing: { SystemMemberStep(member: .init($0), requests: $1) }) { event in
                guard case .step(let step, _, _, _) = event else {
                    Issue.record("Unexpected delivery event")
                    return
                }
                let installed = try #require(step.driver as? Driver<HeldSummer>)
                #expect(installed.outbox.pending.isEmpty)
                let rest = installed.inbox
                try #require(rest.capacity == 3 && rest.pending.count == 1)
                #expect(HeldSummer._deliveryOperation(rest.pending[0].input).action == second)
                let moved = try step.members[0].member.machine(as: HeldSummer.self)
                accepted.append(try moved._systemModelForStep().values)
            }
        #expect(decoded == [sent])
        #expect(accepted == [[2, 5]])

        let offered = try DenseBudgetService().actionCandidates()
        #expect(offered.count == 600)
        #expect(!offered.contains(.inspect(sample: 0)))
        #expect(offered.contains(.inspect(sample: 600)))
        #expect(!offered.contains(.inspect(sample: 601)))
    }

    @Test("Installing an inserted copy keeps its supplied value without evaluating the trapping default")
    func installedCopy() async {
        await #expect(processExitsWith: .success) {
            typealias Element = MissingStartPair.MissingStartElement
            let id = MemberID<Element>(number: 1)
            let context = SystemModels(members: [SystemMemberState(copies: [])],
                                       configuration: .init(value: EmptyModelConfiguration()))
            var doors = LinkedCopies<Element>([:], role: .member(0, "lamps"))
            doors.insert(Element(value: 17), forKey: id)
            let installed = try context.storedCopies(0, as: Element.self, doors)
            let copies = try installed.copies(as: Element.self)
            precondition(copies.count == 1 && copies[0].number == 1)
            let actual = try copies[0].machine._systemModelForStep()
            precondition(actual.storedValue() == 17)

            let current = SystemModels(members: [installed], configuration: context.configuration)
            var retained = try current._doors(0, of: Element.self, role: "lamps")
            retained.insert(Element(value: 3), forKey: id)
            let same = try current.storedCopies(0, as: Element.self, retained)
            let previous = try same.copies(as: Element.self)[0].machine._systemModelForStep()
            precondition(previous.storedValue() == 17)
            var batch: _MemberRequests? = .init(accepting: false)
            retained._exchangeRequests(&batch)
            retained.removeValue(forKey: id)
            retained.insert(Element(value: -4), forKey: id)
            retained._exchangeRequests(&batch)
            let resets = batch!.items
            precondition(resets.count == 1 && resets[0].output.copyNumber == id.number)
            let replaced = try current.storedCopies(0, as: Element.self, retained)
            let replacement = try replaced.copies(as: Element.self)[0].machine._systemModelForStep()
            precondition(replacement.storedValue() == -4)
        }
    }

    @Test func equalIDsInIndependentActorsNeverShareDelivery() async throws {
        let left = try await Hub.Actor()
        let right = try await Hub.Actor()
        let id = MemberID<HubLight>()
        try await left.send(.pair(id: id))
        try await right.send(.pair(id: id))
        try await left.send(.toggle(id: id))
        try await left.settle()
        try await right.settle()
        #expect(try await left.model.lit == [id])
        #expect(try await right.model.lit.isEmpty)
        try await right.send(.toggle(id: id))
        try await left.send(.toggle(id: id))
        try await right.settle()
        try await left.settle()
        #expect(try await left.model.lit.isEmpty)
        #expect(try await right.model.lit == [id])
    }
}
