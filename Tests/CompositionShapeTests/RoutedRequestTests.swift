@_spi(Checking) @testable import SwiftTLA
import Testing

struct RoutedRequestTests {
    typealias Desk = _CheckedSubject<SettlementDesk>

    @Test @MainActor
    func externalOffersHaveTheSameBoundaryOnEveryRoute() async throws {
        let start = try Desk(configuredWith: .init())
        let outside = Desk.Action.submit(item: 6)
        var direct = start
        let session = start.connect { _, _ in }
        let actor = try await MachineActor(machine: start, handler: nil)
        #expect(try !start.isEnabled(outside))
        // A single step finds no successor. Live sends also report which input failed admission.
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: RefusalReasons.unexplained)) {
            try direct.step(outside)
        }
        #expect(direct.snapshot == start.snapshot)
        let outsideDomain = GeneratedMachineError.noMatchingSuccessor(reason: "item is not one of its @In values")
        #expect(throws: outsideDomain) { try direct.send(outside) }
        #expect(throws: outsideDomain) { try session.send(outside) }
        await #expect(throws: MachineActorError.outOfDomain) { try await actor.send(outside) }
        #expect(direct.snapshot == start.snapshot)
        #expect(session.machine.snapshot == start.snapshot)
        let before = try await actor.model
        #expect(before.posted == 0)

        // The sender admits 5. The receiver's external roster stops at 4,
        // but the internal delivery is subject only to its own guard.
        let allowed = Desk.Action.submit(item: 5)
        _ = try direct.send(allowed)
        try session.send(allowed)
        try await actor.send(allowed)
        try await actor.settle()
        let after = try await actor.model
        #expect(after.posted == 5)
        let inbox = try #require(start.wires.firstIndex { $0.carried != nil })
        let child: PendingSettlement = try direct.snapshot.models.model(
            start.wires[inbox].linkedMember, as: _CheckedSubject<PendingSettlement>.self)
        #expect(child.observed == 5)
        #expect(direct.snapshot.queues[inbox].pending.isEmpty)
        #expect(session.machine.snapshot == direct.snapshot)
    }

    @Test func queuedRequestsHonorTheReceiverGuardAndOutsideInputsKeepTheirDomains() throws {
        let start = try Desk(configuredWith: .init())
        let inbox = try #require(start.wires.firstIndex { $0.carried != nil })
        let wire = start.wires[inbox]
        func receiver(_ machine: Desk) throws -> PendingSettlement {
            try machine.snapshot.models.model(wire.linkedMember, as: _CheckedSubject<PendingSettlement>.self)
        }
        func following(_ machine: Desk, _ action: Desk.Action) throws -> Desk {
            let next = try machine.successors(for: action)
            try #require(next.count == 1)
            return next[0]
        }
        let direct = try _CheckedSubject<PendingSettlement>(configuredWith: .init())
        #expect(try direct.successors(for: .record(item: 5)).isEmpty)
        #expect(try start.successors(for: .submit(item: 6)).isEmpty)
        let preparing = try following(start, .begin)
        let busy = try following(preparing, wire.delivery)
        #expect(try receiver(busy).search.pending)
        for room in [false, true] {
            for item in [1, 2, 3, 5] {
                let request: Desk.Action = item == 1 ? .reserve : .submit(item: item)
                let queued = try following(room ? busy : start, request)
                #expect(queued.snapshot.queues[inbox].pending.count == 1)
                #expect(try queued.successors(for: .reserve).isEmpty)
                let row = try queued.successors()
                // The receiver rejects 3. Item 5 is outside its external
                // domain but valid as a posted request from the desk.
                let admitted = item != 3
                let delivered = row.filter { $0.action == wire.delivery }
                #expect(delivered.count == (admitted ? 1 : 0))
                #expect(try queued.successors(for: wire.delivery).map(\.snapshot) == delivered.map(\.machine.snapshot))
                if let result = delivered.first?.machine {
                    let child = try receiver(result)
                    #expect(child.search.pending == room)
                    #expect(child.grants == (item == 1 ? 2 : 1))
                    #expect(child.observed == (item == 1 ? 0 : item))
                    #expect(result.snapshot.queues[inbox].pending.isEmpty)
                }
                let settles = row.filter { $0.action != wire.delivery }
                try #require(settles.count == (room ? 1 : 0))
                if let next = settles.first?.machine {
                    #expect(queued.snapshot.queues[inbox] == next.snapshot.queues[inbox])
                    let child = try receiver(next)
                    #expect(!child.search.pending && child.stock == 0 && child.grants == 1)
                    let late = try next.successors(for: wire.delivery)
                    #expect(late.count == (admitted && item != 1 ? 1 : 0))
                    if let result = late.first { #expect(try receiver(result).observed == item) }
                }
            }
        }
    }
}
