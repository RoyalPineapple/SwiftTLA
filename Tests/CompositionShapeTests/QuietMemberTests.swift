@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// A holder whose member still has steps to take when the first input arrives. The input waits for them, and a turn
/// that changes nothing is no step, so the runs end.
@Suite("A send waits for a member's startup steps, and a turn that changes nothing ends the run")
struct QuietMemberTests {
    /// Before the fix the send threw "The process is not at this step": the input was refused because the member could
    /// still count, and the run never took those steps first.
    @Test func sendRunsTheMembersStartupFirst() throws {
        var machine = try SlowHost.Interleaving.makeMachine()
        try machine.send(.poke)
        // The holder took its one poke: a second has nothing to take.
        #expect(throws: GeneratedMachineError.self) { try machine.send(.poke) }
    }

    /// The in-place step stops at the waiting turn, which leaves the waiter where it stood.
    /// A send the model refuses for its own reason, not only because the member's startup steps can still run, is
    /// refused with the machine as it was: the startup steps wait for an input the model takes.
    @Test func refusedSendLeavesTheStartupPending() throws {
        var machine = try StartupStore.Interleaving.makeMachine()
        let start = machine.snapshot
        #expect(throws: GeneratedMachineError.self) { try machine.send(.take) }
        #expect(machine.snapshot == start)
        try machine.send(.unlock)
        #expect(machine.snapshot != start)
        try machine.send(.take)
        #expect(throws: GeneratedMachineError.self) { try machine.send(.take) }
    }

    @Test func busyShelfDefersButEmptySettledShelfRefuses() throws {
        typealias Machine = StartupCustomer.Interleaving
        var customer = try Machine.makeMachine()
        try customer.step(.request)
        let take = try #require(customer.wires.first { $0.carried != nil }?.delivery)
        let queued = customer.snapshot.queues
        #expect(queued.map(\.pending.count) == [1])
        for level in 1...2 {
            let models = customer.snapshot.models
            let plan = customer.shape(for: models.members)
            var seen: [Machine.Front] = []
            let idle = try customer.idle(models, on: plan) { _, front in seen.append(front) }
            #expect(!idle && seen == [.waiting])
            #expect(try customer.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: level).isEmpty)
            #expect(try !customer.isEnabled(take))
            let successors = try customer.successors()
            try #require(successors.count == 1)
            customer = successors[0].machine
            #expect(customer.snapshot.queues == queued)
        }
        try customer.step(take)
        try customer.step(.request)
        #expect(customer.snapshot.queues == queued)
        #expect(try !customer.isEnabled(take))
        #expect(try customer.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 5) == [.NoUnacceptedMessage])
    }

    @Test func quietnessChecksTheShelfWithoutStoringTrialMachines() throws {
        let start = try StartupStore.Interleaving.makeMachine()
        var machine = start
        var committed = 0
        var stores = 0
        var schedule = _TurnOrder()
        try _runOnModel(
            &machine, input: .unlock, committed: &committed, schedule: &schedule, services: nil, loaded: StartupStore(),
            store: { model in
                stores += 1
                return try start._systemStored(model)
            }, deliver: { _, _ in })
        #expect(committed == 3)
        #expect(stores == 1)
        let settled = try machine._systemModelForStep()
        #expect(settled.open && settled.shelf.stock == 1)
    }

    @Test func silentAndPendingOutputsDistinguishOtherwiseEqualHolders() {
        let silent = NestedMiddle()
        var pending = silent
        pending._said = [.heard]
        #expect(!silent._sameTurnState(as: pending))
        #expect(pending._sameTurnState(as: pending))
        pending._said.removeAll()
        #expect(silent._sameTurnState(as: pending))
    }

    @Test func inPlaceRunEnds() {
        var model = SlowHost()
        var steps = 0
        while model._turnList.contains(where: { model._take($0) }) {
            steps += 1
            if steps > 40_000 { break }
        }
        // 33,000 counts and the turn that ends the count; then the waiter waits, unarmed.
        #expect(steps == 33_001)
        let poked = model._apply(.poke)
        #expect(poked)
        #expect(!model._turnList.contains { model._take($0) })
        #expect(model.waiter.armed)
    }
}
