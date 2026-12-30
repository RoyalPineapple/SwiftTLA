@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

struct LinkedCopiesTests {
    typealias Machine = _CheckedSubject<LinkedHub>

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

    @Test("A nested copy waits for room, while an absent ID really refuses the same request")
    func blockedCopy() throws {
        let id = MemberID<HubLight>(number: 1)
        let bounds = ["hub.lights": 1]
        var owner = try #require(try _CheckedSubject<LinkToHub>.initialMachines(copies: bounds).first)
        try owner.step(.pair(id: id))
        try owner.step(.deliver_self__send_hub)
        try owner.step(.toggle(id: id))
        try owner.step(.deliver_self__send_hub)
        try owner.step(.toggle(id: id))
        let blocked = owner.snapshot
        #expect(try !owner.isEnabled(.deliver_self__send_hub))
        #expect(try owner.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 5).isEmpty)

        let refusals = RefusalReasons()
        try owner.visitLive(.deliver_self__send_hub, inputOnly: false, resuming: .init(picking: nil, refusals: refusals)) { _ in
            Issue.record("The request reached a full copy")
            return false
        }
        #expect(refusals.reason == "A copy's inbox has no room")

        // A fresh expansion and a row consuming the claim's saved rejection
        // both owe exactly one rejection at the original delivery.
        func expand(_ pending: PendingSource<_CheckedSubject<LinkToHub>>) throws {
            var attempts = 0
            var rejected = 0
            try pending.visit { event in
                switch event {
                case .attempt(.deliver_self__send_hub): attempts += 1
                case .capacityRejected(.deliver_self__send_hub): rejected += 1
                case .step(let step): #expect(step.action != .deliver_self__send_hub)
                default: break
                }
                return true
            }
            #expect(attempts == 1 && rejected == 1)
        }
        try expand(PendingSource(owner))
        let pending = PendingSource(owner)
        let failures = try owner.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 5, reading: pending.query)
        #expect(failures.isEmpty)
        let wire = try #require(owner.wires.firstIndex { $0.delivery == .deliver_self__send_hub })
        let source = try #require(owner.linkedSource(reading: pending.query))
        let receipt = try #require(source.demand.withLock { $0.fronts[wire] })
        #expect(receipt.accepted)
        guard case .capacityRejected(.some)? = receipt.first else {
            Issue.record("The claim did not retain the rejected attempt")
            return
        }
        try expand(pending)
        #expect(source.demand.withLock { $0.fronts[wire] == nil })
        #expect(owner.snapshot == blocked)
        try owner.step(._inside_hub(.deliver_self__send_lights(id)))
        try owner.step(.deliver_self__send_hub)
        #expect(owner.snapshot.queues.flatMap(\.pending).isEmpty)

        var missing = try #require(try _CheckedSubject<LinkToAbsentHub>.initialMachines(copies: bounds).first)
        try missing.step(.toggle(id: id))
        #expect(try !missing.isEnabled(.deliver_self__send_hub))
        #expect(try missing.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 1) == [.NoUnacceptedMessage])
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func blockedCopyInTLC() throws {
        let file = testSourceFile("../CheckFixtures/LinkedHubFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path, copies: ["lights": 1])
        func export(_ name: String) throws -> TLAModuleBundle {
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let source = try model.exported()
            return .external(root: .init(name: name, tla: source.tla, cfg: source.configuration))
        }
        let (count, _) = try pinnedTLCDistinctStates(export("LinkToHub"), id: "copied-inbox-full")
        #expect(count == 18)
        let (outcome, log) = try pinnedTLCRun(bundle: export("LinkToAbsentHub"), id: "copied-inbox-refused")
        #expect(outcome == .safetyViolation)
        #expect(log.contains("Invariant NoUnacceptedMessage is violated"))
    }

    @Test("Removing a lower id drops its reply and keeps another inbox")
    func removal() throws {
        var machine = try Machine(configuredWith: .init())
        let first = MemberID<HubLight>(), second = MemberID<HubLight>()
        try machine.step(.pair(id: second))
        try machine.step(.toggle(id: second))
        try machine.step(.pair(id: first))
        try machine.step(.toggle(id: first))
        #expect(machine.layout.runners == [[3], [4]])
        #expect(machine.snapshot.queues.map(\.pending.count) == [0, 0, 1, 1])
        try machine.step(machine.wires[2].delivery)
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 0, 0, 1])
        // Restoring the holder must keep each installed receiver with its own
        // pending input and output, even when the lower ID was inserted last.
        let restored = try machine._systemStored(machine._systemModelForStep())
        #expect(restored.snapshot == machine.snapshot)
        // A full first outbox cannot prevent the second copy from publishing.
        var other = restored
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
        // The reused ID has a fresh inbox and publication queue. Its next
        // response must identify that ID, leaving the surviving sibling lit.
        try machine.step(.toggle(id: first))
        #expect(machine.snapshot.queues.map(\.pending.count) == [0, 0, 1, 0])
        try machine.step(.deliver_self__send_lights(first))
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 0, 0, 0])
        try machine.step(.deliver_lights_outputs(first))
        #expect(try machine._liveState.lit == [first, second])
    }

    @Test("Removing a one-way recipient revokes both accepted input and unpublished output")
    func removeWithBothQueuesFull() throws {
        var machine = try Machine(configuredWith: .init())
        let id = MemberID<HubLight>()
        try machine.step(.pair(id: id))
        let fresh = machine.snapshot
        try machine.step(.toggle(id: id))
        try machine.step(.deliver_self__send_lights(id))
        try machine.step(.toggle(id: id))
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 1])

        try machine.step(.unpair(id: id))
        #expect(machine.snapshot.queues.isEmpty)
        try machine.step(.pair(id: id))
        #expect(machine.snapshot == fresh)
        #expect(try !machine.isEnabled(.deliver_self__send_lights(id)))
        #expect(try !machine.isEnabled(.deliver_lights_outputs(id)))
    }

    @Test("A reset cannot revoke a receiver while a directed request or its answer owns the endpoint")
    func rejectResetBeforeDrain() throws {
        var machine = try Machine(configuredWith: .init())
        let id = MemberID<HubLight>()
        try machine.step(.pair(id: id))
        let wire = try #require(machine.wires.first)
        let endpoint = try wire.endpoint
        var doors = try machine._liveState.$lights
        var batch: _MemberRequests? = .init(accepting: false)
        doors._exchangeRequests(&batch)
        doors.removeValue(forKey: id)
        doors._exchangeRequests(&batch)
        let reset = try #require(batch?.items.first?.output)

        // Addressed doors accept one-way sends only. Supply a conflicting
        // lease directly to check the binding boundary against corrupt input.
        let route = LinkedReturnAddress(hops: [], family: nil, process: "caller", site: 1,
                                        service: "lights", operation: "toggle", retired: false)
        var leases = LinkedLeases()
        let call = try leases.reserve(route, on: endpoint, through: [], capacity: 1)
        func apply<Spec>(_ owner: SystemSnapshot<Spec>) throws {
            var states = owner.snapshot.members
            let routes = SystemRoutes<Spec>(states)
            var outputs: [TransitionEffectObservation] = []
            try Spec.retireCopy(reset, routes: routes, states: &states, leases: &leases, outputs: &outputs)
        }
        #expect(throws: ModelCompositionError.invalidWire(role: "lights", copy: id.number, problem: .invalidRetirement)) {
            try apply(machine)
        }
        try leases.complete(call, at: route)
        #expect(throws: ModelCompositionError.invalidWire(role: "lights", copy: id.number, problem: .invalidRetirement)) {
            try apply(machine)
        }
        #expect(try leases.consume(call).disposition == .resume)
        try apply(machine)
    }

    @Test("A send before removal expires with that copy, even when the same turn reuses its ID")
    func postBeforeRemoval() throws {
        let id = MemberID<MailRecipient>()
        var machine = try _CheckedSubject<MailboxReplacement>(configuredWith: .init())
        try machine.step(.open(id: id))
        try machine.step(.postAndClose(id: id))
        #expect(try machine._liveState.$desks[id] == nil)
        #expect(machine.snapshot.queues.isEmpty)

        try machine.step(.open(id: id))
        try machine.step(.postAndReopen(id: id))
        #expect(machine.snapshot.queues.map(\.pending.count) == [1])
        #expect(try machine._liveState.$desks[id]?.member.order == [])
        // The first send must still have room before the removal can run.
        #expect(try !machine.isEnabled(.postAndClose(id: id)))
        try machine.step(.deliver_self__send_desks(id))
        #expect(try machine._liveState.$desks[id]?.member.order == [2])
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
        var machine = try _CheckedSubject<LinkedLamps>(configuredWith: .init())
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
        let copies = LinkedCopies([id: HubLight()], role: .member(1, "lights"))
        var mapped = copies._assigned(to: .member(2, "lamps"))
        #expect(mapped[id]?.role == "lamps")
        var parent = _MemberRequests(accepting: false)
        var child: _MemberRequests? = parent.child
        mapped._exchangeRequests(&child)
        try mapped[id]?.send(.toggle)
        mapped._exchangeRequests(&child)
        parent.take(&child, from: 3)
        #expect(child == nil)
        let requests = parent.items
        #expect(requests.map { Array($0.owner) } == [[3]])
        #expect(requests.map(\.output.destination) == [.member(2, "lamps")])
        #expect(requests.map(\.output.baseName) == ["_send_lamps"])
        #expect(requests.map(\.output.copyNumber) == [1])
        #expect(requests.allSatisfy { $0.callerCopy == nil })
    }
}
