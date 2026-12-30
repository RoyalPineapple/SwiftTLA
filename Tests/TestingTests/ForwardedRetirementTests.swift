@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct ForwardedRetirementTests {
    private typealias Machine = _CheckedSubject<ForwardedRetirementStore>

    private func shop(_ machine: Machine) throws -> _CheckedSubject<ForwardedRetirementShop> {
        try #require(machine.snapshot.members.compactMap { $0.base as? _CheckedSubject<ForwardedRetirementShop> }.first)
    }

    private func buyer(_ machine: Machine, id: MemberID<Checkout>) throws -> _CheckedSubject<Checkout> {
        let nested = try shop(machine)
        let copy = try #require(nested.snapshot.members.flatMap(\.copies).first { $0.number == id.number })
        return try #require(copy.machine as? _CheckedSubject<Checkout>)
    }

    private func stock(_ machine: Machine) throws -> Inventory {
        try #require(machine.snapshot.members.compactMap { $0.base as? Inventory }.first)
    }

    // Only the outer declaring owner has the service queues. Neither the forwarding
    // shop nor the individual buyer owns a second copy of this inventory.
    private func messages(_ machine: Machine, replies: Bool) -> [TransitionEffectObservation] {
        machine.snapshot.queues.flatMap { queue in
            queue.pending.filter { $0.address?.operation == "reserve" && ($0.baseName == "_return_reserve") == replies }
        }
    }

    private func take(_ action: Machine.Action, on machine: inout Machine, recording turns: inout [RecordedTurn]) throws {
        turns.append(try machine.takeObserved(action))
    }

    private func takeInside(_ machine: inout Machine, recording turns: inout [RecordedTurn],
                            matching matches: (Machine) throws -> Bool) throws {
        let alternatives = try (1...machine.layout.count).flatMap {
            try machine.insideStep($0)
        }.filter { try matches($0.successor) }
        let step = try #require(alternatives.first)
        #expect(alternatives.count == 1)
        try take(step.action, on: &machine, recording: &turns)
        #expect(machine.snapshot == step.successor.snapshot)
    }

    private func checkRetiredRoute(_ machine: Machine, reply: TransitionEffectObservation) throws {
        let address = try #require(reply.address)
        let lease = try #require(reply.lease)
        try #require(address.retired && address.hops.count == 2)
        let saved = try #require(machine.snapshot.leases.completion(lease))
        #expect(saved.hops == address.hops)
        #expect(saved.operation == address.operation)

        var leases = machine.snapshot.leases
        let receipt = try leases.consume(lease)
        #expect(receipt.disposition == .retire && receipt.value == saved)
    }

    @Test("Nested copy bounds govern checked enumeration while live callers supply an explicit ID")
    func inheritedCopyBounds() throws {
        #expect(throws: ModelCompositionError.copiesUnbounded("shop.buyers")) {
            _ = try Machine.initialMachines()
        }

        let first = MemberID<Checkout>(number: 1)
        let second = MemberID<Checkout>(number: 2)
        let starts = try Machine.initialMachines(copies: ["shop.buyers": 2])
        let start = try #require(starts.first)
        let nested = try shop(start)
        #expect(start.copyBounds == ["shop.buyers": 2])
        #expect(nested.copyBounds == ["buyers": 2])
        let choices = try start.steps()
        #expect(Set(choices.map(\.action)) == [.add(id: first), .add(id: second)])

        let zeroStarts = try Machine.initialMachines(copies: ["shop.buyers": 0])
        let zero = try #require(zeroStarts.first)
        let emptyShop = try shop(zero)
        #expect(emptyShop.copyBounds == ["buyers": 0])
        let zeroChoices = try zero.steps()
        #expect(zeroChoices.isEmpty)

        var live = try Machine(configuredWith: .init())
        let explicit = MemberID<Checkout>(number: 42)
        #expect(live.copyBounds.isEmpty)
        try live.step(.add(id: explicit))
        let attached = try buyer(live, id: explicit)._systemModel()
        #expect(!attached.answered && !attached.reserved)
    }

    @Test("Retiring a forwarded caller updates the outer service's message and preserves the replacement", arguments: [false, true])
    func forwardedRetirement(servedBeforeRemoval: Bool) throws {
        let id = MemberID<Checkout>(number: 1)
        let starts = try Machine.initialMachines(copies: ["shop.buyers": 1])
        let start = try #require(starts.first)
        var machine = start
        let first = try start._recordedTurn(nil, from: nil, to: start.snapshot)
        var turns = [try #require(first)]
        #expect(Machine.capacities == [2, 2])

        try take(.add(id: id), on: &machine, recording: &turns)
        let beforeRequest = machine.snapshot
        try takeInside(&machine, recording: &turns) { self.messages($0, replies: false).count == 1 }

        // The shop is owned, but its buyer is linked. The buyer's frame
        // changes independently of the holder's fields and the outer FIFO.
        let suspended = machine.snapshot
        var reset = suspended
        try reset.install(beforeRequest.members)
        #expect(reset.owner == suspended.owner)
        #expect(reset.queues == suspended.queues)
        #expect(Set([reset, suspended]).count == 2)
        try reset.install(suspended.members)
        #expect(Set([reset, suspended]).count == 1)

        let sent = try #require(messages(machine, replies: false).first?.address)
        #expect(sent.path == ["shop", "buyers"])
        #expect(sent.hops.map(\.requirement) == ["supplied", "inventory"])
        #expect(sent.hops.map(\.copy) == [nil, id.number])
        #expect(sent.copy == id.number && !sent.retired)
        #expect(try shop(machine).snapshot.queues.flatMap(\.pending).isEmpty)

        // A valid outer service binding cannot authorize a different inner buyer.
        let lease = try #require(messages(machine, replies: false).first?.lease)
        try #require(sent.hops.count == 2)
        let secondHop = sent.hops[1]
        var forged = sent
        forged.hops[1] = .init(role: secondHop.role, requirement: "unknownLink", copy: secondHop.copy)
        var pending = machine.snapshot.leases
        #expect(throws: ModelCompositionError.invalidLease(endpoint: lease.address.endpoint, ticket: lease.address.ticket, problem: .wrongRoute)) {
            try pending.complete(lease, at: forged)
        }
        try pending.complete(lease, at: sent)
        #expect(pending.completion(lease) == sent)

        if servedBeforeRemoval {
            try takeInside(&machine, recording: &turns) { self.messages($0, replies: true).count == 1 }
            #expect(try stock(machine).available == false)
            #expect(messages(machine, replies: true).first?.address == sent)
        }

        // This input runs an owned child's removal, but the affected request or
        // reply resides in the outer owner's physical queue.
        try take(.remove(id: id), on: &machine, recording: &turns)
        #expect(try shop(machine).snapshot.members.flatMap(\.copies).isEmpty)
        let surviving = try #require(messages(machine, replies: servedBeforeRemoval).first?.address)
        var expectedRetirement = sent
        expectedRetirement.retired = true
        #expect(surviving == expectedRetirement)
        if servedBeforeRemoval {
            let retiredReply = try #require(messages(machine, replies: true).first)
            try checkRetiredRoute(machine, reply: retiredReply)
        }

        try take(.replace(id: id), on: &machine, recording: &turns)
        #expect(try !buyer(machine, id: id)._systemModel().answered)
        #expect(try !buyer(machine, id: id)._systemModel().reserved)
        try takeInside(&machine, recording: &turns) {
            self.messages($0, replies: false).contains { $0.address?.retired == false }
        }
        let waiting = try buyer(machine, id: id).snapshot
        let live = try #require(messages(machine, replies: false).first { $0.address?.retired == false }?.address)
        #expect(live == sent)

        if !servedBeforeRemoval {
            try takeInside(&machine, recording: &turns) {
                self.messages($0, replies: true).first?.address == expectedRetirement
            }
        }
        let oldReply = try #require(messages(machine, replies: true).first)
        #expect(oldReply.address == expectedRetirement)
        #expect(try oldReply.value(as: Bool.self))
        #expect(try stock(machine).available == false)
        #expect(messages(machine, replies: false).first?.address == live)
        try checkRetiredRoute(machine, reply: oldReply)

        try takeInside(&machine, recording: &turns) {
            self.messages($0, replies: true).isEmpty && self.messages($0, replies: false).first?.address == live
        }
        #expect(try buyer(machine, id: id).snapshot == waiting)
        #expect(try !buyer(machine, id: id)._systemModel().answered)
        #expect(try stock(machine).available == false)

        // Complete the replacement's own request. It must observe the old
        // accepted service effect as a false response, in its own later turn.
        try takeInside(&machine, recording: &turns) { self.messages($0, replies: true).first?.address == live }
        let newReply = try #require(messages(machine, replies: true).first)
        #expect(newReply.address == live)
        #expect(try !newReply.value(as: Bool.self))
        try takeInside(&machine, recording: &turns) { self.messages($0, replies: true).isEmpty }
        #expect(try !buyer(machine, id: id)._systemModel().answered)
        try takeInside(&machine, recording: &turns) { try self.buyer($0, id: id)._systemModel().answered }
        #expect(try buyer(machine, id: id)._systemModel().answered)
        #expect(try !buyer(machine, id: id)._systemModel().reserved)
        #expect(try machine.isIdle)

        // Replay the manually chosen schedule with the full forwarded addresses.
        var verified = try Machine.replayStart(in: starts, matching: turns.first)
        try verified.replay(afterStart: turns.dropFirst())
        try verified.validateFinding(.reinserted, after: turns.count - 1)
        #expect(verified.snapshot == machine.snapshot)
    }
}
