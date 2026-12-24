@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct ForwardedRetirementTests {
    private typealias Machine = ForwardedRetirementStore.Machine

    private func shop(_ machine: Machine) throws -> ForwardedRetirementShop.Machine {
        try #require(machine.snapshot.members.compactMap { $0.base as? ForwardedRetirementShop.Machine }.first)
    }

    private func buyer(_ machine: Machine, id: MemberID<Checkout>) throws -> Checkout.Machine {
        let nested = try shop(machine)
        let copy = try #require(nested.snapshot.members.flatMap(\.copies).first { $0.number == id.number })
        return try #require(copy.machine as? Checkout.Machine)
    }

    private func stock(_ machine: Machine) throws -> Inventory.Machine {
        try #require(machine.snapshot.members.compactMap { $0.base as? Inventory.Machine }.first)
    }

    // Only the outer declaring owner has the service queues. Neither the forwarding
    // shop nor the individual buyer owns a second copy of this inventory.
    private func messages(_ machine: Machine, replies: Bool) -> [TransitionEffectObservation] {
        machine.snapshot.queues.flatMap { queue in
            queue.filter { $0.address?.operation == "reserve" && ($0.baseName == "_return_reserve") == replies }
        }
    }

    private func take(_ action: Machine.Action, on machine: inout Machine, recording turns: inout [RecordedTurn]) throws {
        let before = machine.snapshot
        try machine.step(action)
        let turn = try machine._recordedTurn(action, from: before, to: machine.snapshot)
        turns.append(try #require(turn))
    }

    private func takeInside(_ machine: inout Machine, recording turns: inout [RecordedTurn],
                            matching matches: (Machine) throws -> Bool) throws {
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let alternatives = try (1...machine.layout.count).flatMap {
            try machine.insideStep($0, checking: &context)
        }.filter { try matches($0.machine) }
        let step = try #require(alternatives.first)
        #expect(alternatives.count == 1)
        try take(step.action, on: &machine, recording: &turns)
        #expect(machine.snapshot == step.machine.snapshot)
    }

    private func checkRetiredRoute(_ machine: Machine, reply: TransitionEffectObservation) throws {
        let outbox = try #require(machine.wires.first {
            $0.carried == nil && $0.senderRole(in: ForwardedRetirementStore._SwiftTLASystem.members) == "inventory"
        })
        let address = try #require(reply.address)
        try #require(address.retired && address.hops.count == 2)
        let valid = try outbox.receiverSteps(machine.snapshot.members, configuration: machine.snapshot.configuration, front: reply)
        let retirement = try #require(valid.first)
        #expect(valid.count == 1)
        #expect(retirement.members.isEmpty && retirement.requests.isEmpty)

        // Preserve the outer service binding, operation, value and lifetime.
        // Only the inner buyer's requirement is invalid.
        let secondHop = address.hops[1]
        var forged = reply
        forged.address?.hops[1] = .init(role: secondHop.role, requirement: "unknownLink", copy: secondHop.copy)
        #expect(forged.address?.hops.first == address.hops.first)
        #expect(forged.address?.retired == true)
        #expect(forged.baseName == reply.baseName)
        #expect(throws: SystemMachineError.memberMismatch) {
            _ = try outbox.receiverSteps(machine.snapshot.members, configuration: machine.snapshot.configuration, front: forged)
        }
    }

    @Test("Nested copy bounds govern checked enumeration while live callers supply an explicit ID")
    func inheritedCopyBounds() throws {
        #expect(throws: SystemMachineError.copiesUnbounded("shop.buyers")) {
            _ = try Machine.initialMachines()
        }

        let first = MemberID<Checkout>(number: 1)
        let second = MemberID<Checkout>(number: 2)
        let starts = try Machine.initialMachines(copies: ["shop.buyers": 2])
        let start = try #require(starts.first)
        let nested = try shop(start)
        #expect(start.copyBounds == ["shop.buyers": 2])
        #expect(nested.copyBounds == ["buyers": 2])
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let choices = try start.steps(checking: &context)
        #expect(Set(choices.map(\.action)) == [.add(id: first), .add(id: second)])

        let zeroStarts = try Machine.initialMachines(copies: ["shop.buyers": 0])
        let zero = try #require(zeroStarts.first)
        let emptyShop = try shop(zero)
        #expect(emptyShop.copyBounds == ["buyers": 0])
        var zeroContext = CheckingContext(registers: Machine.CheckingRegisters())
        let zeroChoices = try zero.steps(checking: &zeroContext)
        #expect(zeroChoices.isEmpty)

        var live = try Machine.makeMachine()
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
        try takeInside(&machine, recording: &turns) { self.messages($0, replies: false).count == 1 }

        let sent = try #require(messages(machine, replies: false).first?.address)
        #expect(sent.path == ["shop", "buyers"])
        #expect(sent.hops.map(\.requirement) == ["supplied", "inventory"])
        #expect(sent.hops.map(\.copy) == [nil, id.number])
        #expect(sent.copy == id.number && !sent.retired)
        #expect(try shop(machine).snapshot.queues.flatMap { $0 }.isEmpty)

        if servedBeforeRemoval {
            try takeInside(&machine, recording: &turns) { self.messages($0, replies: true).count == 1 }
            #expect(try stock(machine).state.available == false)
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
        #expect(try stock(machine).state.available == false)
        #expect(messages(machine, replies: false).first?.address == live)
        try checkRetiredRoute(machine, reply: oldReply)

        try takeInside(&machine, recording: &turns) {
            self.messages($0, replies: true).isEmpty && self.messages($0, replies: false).first?.address == live
        }
        #expect(try buyer(machine, id: id).snapshot == waiting)
        #expect(try !buyer(machine, id: id)._systemModel().answered)
        #expect(try stock(machine).state.available == false)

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
        let replay = try SystemReplay<ForwardedRetirementStore._SwiftTLASystem>(
            configuration: start.configuration, copies: ["shop.buyers": 1], turns: turns, cycleStart: nil, property: .reinserted)
        var verified = replay.start
        try replay.run(&verified)
        #expect(verified.snapshot == machine.snapshot)
    }
}
