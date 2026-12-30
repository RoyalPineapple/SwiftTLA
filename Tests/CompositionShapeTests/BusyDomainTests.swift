@_spi(Checking) @testable import SwiftTLA
import Testing

struct BusyDomainTests {
    @Test(arguments: [1, 2])
    func guardUsesTheStateThatTakesTheInput(_ item: Int) throws {
        var pending = ShrinkingDomain()
        pending.begin()
        let root = try _CheckedSubject<ShrinkingDomain>(configuredWith: .init())
        var machine = try root._systemStored(pending)
        let input = _CheckedSubject<ShrinkingDomain>.Action.choose(item: item)
        var schedule = _TurnOrder()
        var seen: [ShrinkingDomain] = []
        func send() throws {
            try MachineRun.run(&machine, input: input, schedule: &schedule, admitted: true, everyStep: true) { _, step in
                seen.append(try step._systemModelForStep())
            }
        }

        // A pending owned turn does not preempt the input. The handler removes 2 only after selection.
        try send()
        try #require(seen.count == 2)
        #expect(seen[0].search.pending && seen[0].available == [1, 2])
        #expect(!seen[1].search.pending && seen[1].available == [1])
        #expect(seen.map(\.selected) == [item, item])
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 1)
        let final = try machine._systemModelForStep()
        #expect(!final.search.pending)
        #expect(final.available == [1])
        #expect(final.selected == item)

        if item == 2 {
            let settled = machine.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "no longer available")) { try send() }
            #expect(machine.snapshot == settled)
            #expect(!schedule.execution.hasCommitted)
            #expect(seen.count == 2)
        }
    }

    @Test func actorDrainsPendingTurnBeforeLabellingTheNextInput() async throws {
        var pending = ShrinkingDomain()
        pending.begin()
        let root = try _CheckedSubject<ShrinkingDomain>(configuredWith: .init())
        let machine = try root._systemStored(pending)
        let log = StepLog<_CheckedSubject<ShrinkingDomain>>()
        let actor = try await MachineActor(machine: machine, observing: { log.append($0) }, handler: nil)
        let refusal = GeneratedMachineError.noMatchingSuccessor(reason: "no longer available")
        await #expect(throws: refusal) { try await actor.send(.choose(item: 2)) }
        try await actor.send(.choose(item: 1))
        let steps = log.all
        try #require(steps.count == 2)
        #expect(steps[0].input == nil)
        #expect(steps[0].before == machine.snapshot)
        #expect(steps[0].after == steps[1].before)
        #expect(steps[1].input == .choose(item: 1))
        let final = try await actor.model
        #expect(final.selected == 1)
    }
}
