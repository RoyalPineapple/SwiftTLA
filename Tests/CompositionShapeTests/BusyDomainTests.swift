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
        var seen: [Int] = []
        func send() throws {
            try MachineRun.run(&machine, input: input, schedule: &schedule, admitted: true, everyStep: true) { _, step in
                let model = try step._systemModelForStep()
                #expect(model.available == [1])
                seen.append(model.selected)
            }
        }
        if item == 2 {
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "no longer available")) { try send() }
        } else {
            try send()
        }
        let final = try machine._systemModelForStep()
        #expect(!final.search.pending)
        #expect(final.available == [1])
        #expect(final.selected == (item == 2 ? 0 : 1))
        #expect(seen == (item == 2 ? [0] : [0, 1]))
        #expect(schedule.execution.committed + (schedule.execution.inputCommitted ? 1 : 0) == seen.count)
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
