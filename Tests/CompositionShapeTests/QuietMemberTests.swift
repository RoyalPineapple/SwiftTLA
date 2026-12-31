@testable import SwiftTLA
import SwiftTLAMacros
import Testing

@Suite("An input may precede startup turns, and a turn that changes nothing ends the run")
struct QuietMemberTests {
    @Test func acceptedInputPrecedesTheMembersStartup() throws {
        var machine = try _CheckedSubject<SlowHost>(configuredWith: .init())
        var first = machine
        try first.step(.poke)
        let opening = try first._systemModel()
        #expect(opening.pokes == 1 && opening.waiter.armed && opening.waiter.count == 0)
        try machine.send(.poke)
        let settled = try machine._systemModel()
        #expect(settled.pokes == 1 && settled.waiter.armed && settled.waiter.count == 33_000)
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "pokes == 0 does not hold")) {
            try machine.send(.poke)
        }
        #expect(machine.snapshot == before)
    }

    /// A refusal cannot start the shelf. An accepted unlock settles it.
    @Test func refusedSendLeavesTheStartupPending() throws {
        var machine = try _CheckedSubject<StartupStore>(configuredWith: .init())
        let start = machine.snapshot
        #expect(throws: GeneratedMachineError.self) { try machine.send(.take) }
        #expect(machine.snapshot == start)
        try machine.send(.unlock)
        #expect(machine.snapshot != start)
        try machine.send(.take)
        #expect(throws: GeneratedMachineError.self) { try machine.send(.take) }
    }

    @Test func theSameQueuedHeadDependsOnStockEvenWhileTheShelfCanRun() throws {
        typealias Machine = _CheckedSubject<StartupCustomer>
        var customer = try Machine(configuredWith: .init())
        try customer.step(.request)
        let take = try #require(customer.wires.first { $0.carried != nil }?.delivery)
        let queued = customer.snapshot.queues
        #expect(queued.map(\.pending.count) == [1])
        let claim = Machine.Property.NoUnacceptedMessage
        for level in 1...2 {
            let models = customer.snapshot.models
            let plan = customer.shape(for: models.members)
            var seen: [Machine.Front] = []
            let idle = try customer.idle(models, on: plan) { _, front in seen.append(front) }
            #expect(!idle)
            let stocked = level == 2
            #expect(seen == [stocked ? .accepted : .refused])
            let violations = try customer.violatedInvariants(checking: [claim], atLevel: level)
            #expect(violations == (stocked ? [] : [claim]))
            #expect(try customer.isEnabled(take) == stocked)
            let successors = try customer.successors()
            try #require(successors.count == (stocked ? 2 : 1))
            if stocked {
                var early = customer
                try early.step(take)
                #expect(early.snapshot.queues.map(\.pending.count) == [0])
            }
            customer = try #require(successors.first { $0.action != take }).machine
            #expect(customer.snapshot.queues == queued)
        }
        try customer.step(take)
        try customer.step(.request)
        #expect(customer.snapshot.queues == queued)
        #expect(try !customer.isEnabled(take))
        #expect(try customer.violatedInvariants(checking: [claim], atLevel: 5) == [claim])
    }

    @Test func theShelfSettlesWithoutStoringIntermediateMachines() throws {
        let start = try _CheckedSubject<StartupStore>(configuredWith: .init())
        var machine = start
        var stores = 0
        var schedule = _TurnOrder()
        try schedule.withRun(.actor) { active in
            try _runOnModel(
                &machine, input: .unlock, cursor: .init(picking: nil), schedule: &active, services: nil, loaded: StartupStore(),
                store: { model in
                    stores += 1
                    return try start._systemStored(model)
                }, deliver: { _, _ in })
        }
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 2)
        #expect(stores == 1)
        let settled = try machine._systemModelForStep()
        #expect(settled.open && settled.shelf.stock == 1)
    }

    @Test func failedObserverKeepsTheSingleStoredInputBeforeAnyTurn() throws {
        enum Fault: Error { case observer, duplicateStore }
        let start = try _CheckedSubject<StartupStore>(configuredWith: .init())
        var machine = start
        var stores = 0
        var order = _TurnOrder()
        #expect(throws: Fault.observer) {
            try order.withRun(.actor) { active in
                try _runOnModel(&machine, input: .unlock, cursor: .init(picking: nil), everyStep: true,
                                schedule: &active, services: nil, loaded: StartupStore(),
                                store: { model in
                                    stores += 1
                                    if stores > 1 { throw Fault.duplicateStore }
                                    return try start._systemStored(model)
                                }, deliver: { _, _ in throw Fault.observer })
            }
        }
        let held = try machine._systemModelForStep()
        #expect(stores == 1 && held.open && held.shelf.stock == 0)
        #expect(order.execution.phase == .stopped && order.execution.inputCommitted && order.execution.committed == 0)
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
