@_spi(Checking) @testable import SwiftTLA
import Testing

struct StrictOwnedPickTests {
    private struct Seed: RandomNumberGenerator {
        let value: UInt64
        mutating func next() -> UInt64 { value }
    }

    @Test func aGuardBeforeTheChoiceCanRefuseWithoutAmbiguity() throws {
        var machine = try _CheckedSubject<StrictPickRoom>(configuredWith: .init())
        #expect(try machine.isIdle)
        _ = try machine.sendTakingOnlyOutcome(.accept)
        let result = try machine._liveState
        #expect(result.accepted && !result.heard && !result.bell.armed)
    }

    // StrictPick.mixed: the authored choice occurs before the handler.
    // The checker sees two alternatives, even though only one moves.
    @Test func strictRunKeepsTheAcceptedInputButStopsBeforeTheHandler() throws {
        var ready = StrictPickRoom()
        ready.start()
        var machine = try _CheckedSubject<StrictPickRoom>(configuredWith: .init())._systemStored(ready)
        let before = machine.snapshot
        let row = try machine.siteBindings(1)
        try #require(row.count == 2)
        #expect(row.filter { $0.member.snapshot == before }.count == 1)
        #expect(row.filter { $0.member.snapshot != before }.count == 1)
        #expect(try machine.isEnabled(.accept))
        var schedule = _TurnOrder()
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try MachineRun.run(&machine, input: nil, schedule: &schedule) { _, _ in }
        }
        #expect(schedule.execution.committed == 0 && machine.snapshot == before)
        let accepted = try #require(try machine.successors().first { $0.action == .accept })
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try machine.sendTakingOnlyOutcome(.accept)
        }
        #expect(machine.snapshot == accepted.machine.snapshot)
        let result = try machine._liveState
        #expect(result.bell.armed && !result.heard && result.accepted)
    }

    // Seed 3 tries false first. After true is handled, both alternatives
    // are silent at the root and the run must settle at the same process PC.
    @Test(arguments: [UInt64(3), 0])
    func aLivePickerRetriesTheDroppedOfferAndSettles(_ seed: UInt64) throws {
        var random = Seed(value: seed)
        var machine = try _CheckedSubject<StrictPickRoom>(configuredWith: .init())
        let outputs = try machine.send(.start, using: &random)
        #expect(outputs.isEmpty)
        let result = try machine._liveState
        #expect(result.bell.armed && result.heard && !result.accepted)
        #expect(try !machine.isIdle)
        #expect(try machine.isEnabled(.accept))
    }
}
