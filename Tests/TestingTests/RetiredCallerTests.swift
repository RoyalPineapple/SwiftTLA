@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct RetiredCallerTests {
    private typealias Machine = _CheckedSubject<RetiredCallerStore>

    // Inspect the actual physical queues, not a reconstruction of what a request may have produced.
    private func messages(_ machine: Machine, replies: Bool) -> [TransitionEffectObservation] {
        machine.snapshot.queues.flatMap { queue in
            queue.pending.filter { message in
                message.address?.operation == "reserve" && (message.baseName == "_return_reserve") == replies
            }
        }
    }

    private func caller(_ machine: Machine, id: MemberID<Checkout>) throws -> _CheckedSubject<Checkout> {
        let copy = try #require(machine.snapshot.members.flatMap(\.copies).first { $0.number == id.number })
        return try #require(copy.machine as? _CheckedSubject<Checkout>)
    }

    private func inventory(_ machine: Machine) throws -> Inventory {
        try #require(machine.snapshot.members.compactMap { $0.base as? Inventory }.first)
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

    // Serve the original call on either side of removal. Its accepted service effect must survive,
    // but its return cannot change the waiting slot belonging to a later copy with the same id.
    @Test("An old result is retired when its caller ID is reused", arguments: [false, true])
    func retiredResult(servedBeforeRemoval: Bool) throws {
        let id = MemberID<Checkout>(number: 1)
        let starts = try Machine.initialMachines(copies: ["buyers": 1])
        let start = try #require(starts.first)
        var machine = start
        let initial = try start._recordedTurn(nil, from: nil, to: start.snapshot)
        var turns = [try #require(initial)]
        try take(.add(id: id), on: &machine, recording: &turns)
        try takeInside(&machine, recording: &turns) { self.messages($0, replies: false).count == 1 }
        let sent = try #require(messages(machine, replies: false).first?.address)
        let original = try #require(messages(machine, replies: false).first?.lease)
        #expect(machine.snapshot.leases.disposition(original) == .resume)
        #expect(sent.copy == id.number)
        #expect(!sent.retired)

        // Only the saved route may become a completion.
        var forged = sent
        let originalHop = try #require(sent.hops.first)
        forged.hops[0] = .init(role: originalHop.role, requirement: "unknownLink", copy: originalHop.copy)
        var pendingLeases = machine.snapshot.leases
        #expect(throws: ModelCompositionError.invalidLease(endpoint: original.address.endpoint, ticket: original.address.ticket,
                                                        problem: .wrongRoute)) {
            try pendingLeases.complete(original, at: forged)
        }
        try pendingLeases.complete(original, at: sent)
        #expect(pendingLeases.completion(original) == sent)

        // Both replies carry Bool. Only reserve can complete this suspension.
        let response = Inventory.StepReply.reserve(true)
        let received = try Inventory._stepResponse(response, matching: sent.operation, recording: false)
        #expect(received == nil)
        for recording in [false, true] {
            #expect(throws: ModelCompositionError.wrongReply(expected: sent.operation, actual: Inventory._LinkedOperation_remove)) {
                try Inventory._stepResponse(.remove(true), matching: sent.operation, recording: recording)
            }
        }
        let label = try #require(try Inventory._stepResponse(response, matching: sent.operation, recording: true))
        #expect(label.baseName == "_return_reserve")
        #expect(try label.value(as: Bool.self))
        var buyer = try caller(machine, id: id)._systemModelForStep()
        let pending = _ownedIdentity(buyer)
        #expect(throws: TransitionEffectError.invalidRequest) {
            try Checkout._SwiftTLASystem._receive(Inventory.StepReply.remove(true), address: sent, on: &buyer)
        }
        #expect(_ownedIdentity(buyer) == pending)
        try Checkout._SwiftTLASystem._receive(Inventory.StepReply.reserve(true), address: sent, on: &buyer)
        #expect(_ownedIdentity(buyer) != pending)

        if servedBeforeRemoval {
            try takeInside(&machine, recording: &turns) { self.messages($0, replies: true).count == 1 }
            #expect(try inventory(machine).available == false)
            #expect(messages(machine, replies: true).first?.address == sent)
        }

        try take(.remove(id: id), on: &machine, recording: &turns)
        #expect(machine.snapshot.members.flatMap(\.copies).isEmpty)
        let surviving = try #require(messages(machine, replies: servedBeforeRemoval).first?.address)
        #expect(machine.snapshot.leases.disposition(original) == .retire)
        #expect(surviving.retired)
        #expect(surviving.copy == id.number)
        #expect(surviving.hops == sent.hops)

        try take(.replace(id: id), on: &machine, recording: &turns)
        let replacement = try caller(machine, id: id)
        #expect(try !replacement._systemModel().answered)
        #expect(try !replacement._systemModel().reserved)
        try takeInside(&machine, recording: &turns) {
            self.messages($0, replies: false).contains { $0.address?.retired == false }
        }
        let waiting = try caller(machine, id: id).snapshot
        let live = try #require(messages(machine, replies: false).first { $0.address?.retired == false }?.address)
        let current = try #require(messages(machine, replies: false).first { $0.address?.retired == false }?.lease)
        #expect(current.address.endpoint == original.address.endpoint)
        #expect(current.address.ticket != original.address.ticket)
        #expect(machine.snapshot.leases.disposition(current) == .resume)
        #expect(live.hops == sent.hops)
        #expect(live.site == sent.site)
        #expect(!live.retired)

        if !servedBeforeRemoval {
            try takeInside(&machine, recording: &turns) {
                self.messages($0, replies: true).first?.address?.retired == true
            }
            #expect(try inventory(machine).available == false)
        }
        let oldReply = try #require(messages(machine, replies: true).first)
        #expect(oldReply.lease == original)
        #expect(machine.snapshot.leases.completion(original) == sent)
        #expect(machine.snapshot.leases.completion(current) == nil)
        #expect(oldReply.address?.retired == true)
        #expect(try oldReply.value(as: Bool.self))
        #expect(messages(machine, replies: false).first?.address == live)

        // A projected label marks retirement. The saved continuation
        // belongs only to its original caller, even on a stale reply.
        var leases = machine.snapshot.leases
        #expect(throws: ModelCompositionError.invalidLease(endpoint: current.address.endpoint, ticket: current.address.ticket,
                                                        problem: .noMatchingCompletion)) {
            _ = try leases.consume(current)
        }
        let owner = original.caller
        let wrongOwner = LeasePool.Call(address: original.address, caller: LeasePool.caller(
            path: owner.path + [0], key: owner.key, lifetime: owner.lifetime, process: owner.process, site: owner.site))
        #expect(throws: ModelCompositionError.invalidLease(endpoint: wrongOwner.address.endpoint, ticket: wrongOwner.address.ticket,
                                                        problem: .noMatchingCompletion)) {
            _ = try leases.consume(wrongOwner)
        }
        let receipt = try leases.consume(original)
        #expect(receipt.value == sent && receipt.disposition == .retire)
        #expect(leases.disposition(current) == .resume)

        try takeInside(&machine, recording: &turns) {
            self.messages($0, replies: true).isEmpty && self.messages($0, replies: false).first?.address == live
        }
        #expect(machine.snapshot.leases.disposition(original) == .invalid)
        #expect(machine.snapshot.leases.completion(original) == nil)
        #expect(machine.snapshot.leases.disposition(current) == .resume)
        #expect(try caller(machine, id: id).snapshot == waiting)
        #expect(try !caller(machine, id: id)._systemModel().answered)
        #expect(try inventory(machine).available == false)

        // The replacement is still awaiting its own request and receives the service's negative answer.
        try takeInside(&machine, recording: &turns) {
            self.messages($0, replies: true).first?.address == live
        }
        let newReply = try #require(messages(machine, replies: true).first)
        #expect(try !newReply.value(as: Bool.self))
        try takeInside(&machine, recording: &turns) { self.messages($0, replies: true).isEmpty }
        #expect(try !caller(machine, id: id)._systemModel().answered)
        try takeInside(&machine, recording: &turns) { try self.caller($0, id: id)._systemModel().answered }
        #expect(try caller(machine, id: id)._systemModel().answered)
        #expect(try !caller(machine, id: id)._systemModel().reserved)
        #expect(machine.snapshot.leases.disposition(current) == .invalid)
        #expect(try machine.isIdle)

        // Replay the complete hand-selected interleaving against the concrete bounded machine.
        let authenticated = try Machine.replayStart(in: starts, matching: turns.first)
        var verified = authenticated
        try verified.replay(afterStart: turns.dropFirst())
        try verified.validateFinding(.reinserted, after: turns.count - 1)
        #expect(verified.snapshot == machine.snapshot)
        let staleTurn = try #require(turns.firstIndex { turn in
            turn.events.delivered.contains { $0.address?.retired == true && $0.effect == "_return_reserve" }
        })
        let recorded = turns[staleTurn]
        var changed = recorded.events
        let staleMessage = try #require(changed.delivered.firstIndex { $0.address?.retired == true })
        changed.delivered[staleMessage].address?.retired = false
        turns[staleTurn] = recorded.replacingEvents(changed)
        var wrong = authenticated
        try expectTurnMismatch(at: staleTurn) {
            try wrong.replay(afterStart: turns.dropFirst())
        }
    }

    @Test("The bounded check can remove and reinsert the same ID")
    func boundedLifecycle() async throws {
        let checked = try await #check(RetiredCallerStore.self, copies: [\.$buyers: 1])
        let concrete = try await #check(RetiredCallerStore.self, copies: [\.$buyers: 1], maximumStates: 200)
        #expect(checked.claims["reinserted"] == .reached)
        #expect(concrete.claims == checked.claims)
        let roles = try #require(checked.linkedRoles)
        #expect(roles.first { $0.name == "buyers" }?.fallback == "process scheduling")
        #expect(roles.first { $0.name == "inventory" }?.fallback == "no equivalent states")
        #expect(checked.exploredKeys == nil)
        #expect(checked.distinctStates == concrete.distinctStates)
        let witness = try #require(checked.witnesses["reinserted"])
        let starts = try Machine.initialMachines(copies: ["buyers": 1])
        let turns = witness.steps.compactMap(\.turn)
        var replayed = try Machine.replayStart(in: starts, matching: turns.first)
        try replayed.replay(afterStart: turns.dropFirst())
        try replayed.validateFinding(.reinserted, after: turns.count - 1)
        #expect(try replayed._systemModel().phase == 3)
    }
}

extension RetiredCallerTests {
    private func projected(_ machine: Machine, name: String) throws -> TLAValue {
        let entries = try machine.formalProjection(of: machine.snapshot).entries
        let field = try #require(entries.first {
            $0.token.description.hasPrefix("buyers") && $0.token.description.lowercased().hasSuffix(name)
        })
        return field.value
    }

    private func checkFairTurn(_ machine: Machine, id: MemberID<Checkout>, otherID: MemberID<Checkout>) throws {
        let conditions = try machine.fairnessConditions()
        let prefix = "buyers[\(id)]."
        let otherPrefix = "buyers[\(otherID)]."
        let fair = conditions.filter { $0.name.hasPrefix(prefix) }
        let other = conditions.filter { $0.name.hasPrefix(otherPrefix) }
        try #require(!fair.isEmpty && !other.isEmpty)
        let candidates = try machine.steps().filter {
            self.messages($0.successor, replies: false).contains { $0.address?.copy == id.number && $0.address?.retired == false }
        }
        let send = try #require(candidates.first)
        #expect(candidates.count == 1)
        #expect(fair.contains { $0.matches(send.action) })
        #expect(!other.contains { $0.matches(send.action) })
    }

    @Test("An initially empty bound copy retains its fields and per-ID fairness after reuse")
    func boundCopyTemplate() throws {
        let id = MemberID<Checkout>(number: 1)
        let otherID = MemberID<Checkout>(number: 2)
        let starts = try Machine.initialMachines(copies: ["buyers": 2])
        var machine = try #require(starts.first)
        var turns: [RecordedTurn] = []

        #expect(try projected(machine, name: "answered") == .function([:]))
        #expect(try projected(machine, name: "reserved") == .function([:]))
        try take(.add(id: id), on: &machine, recording: &turns)
        #expect(try projected(machine, name: "answered") == .function([id.tlaValue: .bool(false)]))
        #expect(try projected(machine, name: "reserved") == .function([id.tlaValue: .bool(false)]))
        try checkFairTurn(machine, id: id, otherID: otherID)

        try takeInside(&machine, recording: &turns) { self.messages($0, replies: false).count == 1 }
        try take(.remove(id: id), on: &machine, recording: &turns)
        #expect(try projected(machine, name: "answered") == .function([:]))
        #expect(try projected(machine, name: "reserved") == .function([:]))
        try take(.replace(id: id), on: &machine, recording: &turns)
        #expect(try projected(machine, name: "answered") == .function([id.tlaValue: .bool(false)]))
        #expect(try projected(machine, name: "reserved") == .function([id.tlaValue: .bool(false)]))
        try checkFairTurn(machine, id: id, otherID: otherID)
    }
}
