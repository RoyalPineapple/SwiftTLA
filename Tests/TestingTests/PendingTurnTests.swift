import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// A turn that returns `.pending` without changing the model is a wait, not a step: no successor in the checker, no
/// step for `send` or `step`. `PendingTurnTLCTests` holds TLC on the export to the same answers.
@Suite("A pending turn that changes nothing waits")
struct PendingTurnTests {
    @Test("A waiting turn after an output does not satisfy the process's fairness")
    func waitAfterOutputIsNoStep() async throws {
        let report = try await #check(PendingAfterOutput.self)
        #expect(report.outcome == .held)
        #expect(report.claims["finishes"] == .held)
    }

    @Test("An owned member waiting at .pending leaves the holder's input open")
    func ownedWaitLeavesInputsOpen() async throws {
        let report = try await #check(PendingOwnedMember.self)
        #expect(report.outcome == .held)
        #expect(report.claims["opened"] == .reached)
        // Waiting, unlocked, finished: the same graph as the wait written with `#when`.
        #expect(report.distinctStates == 3)
    }

    @Test("send takes the holder's input while an owned member waits, then the member finishes")
    func ownedWaitTakesSend() throws {
        var machine = try PendingOwnedMember.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.unlock])
        try machine.send(.unlock)
        // The door is open: its own `#when(!open)` refuses a second unlock.
        #expect(throws: GeneratedMachineError.self) { try machine.send(.unlock) }
    }

    @Test("send returns while a lone process waits at .pending")
    func loneWaitReturnsFromSend() throws {
        var machine = try PendingLoneWait.Machine.makeMachine()
        try machine.send(.poke)
        #expect(machine.state.pokes == 1)
        try machine.send(.unlock)
        try machine.send(.poke)
        #expect(machine.state.pokes == 2)
        #expect(machine.state.open)
    }

    @Test("A pending turn whose only change is an output is a step")
    func outputOnlyPendingIsAStep() async throws {
        let report = try await #check(PendingAnnouncementListener.self)
        #expect(report.outcome == .held)
    }
}
