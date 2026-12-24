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

    @Test("step refuses a lone waiting turn, as the checker has no successor for it")
    func loneStepAgreesWithCheck() throws {
        var machine = try PendingLoneWait.Machine.makeMachine()
        #expect(try !machine.enabledActions().contains(.waitOpen))
        #expect(throws: GeneratedMachineError.self) { try machine.step(.waitOpen) }
        try machine.step(.unlock)
        #expect(try machine.enabledActions().contains(.waitOpen))
        try machine.step(.waitOpen)
        #expect(try !machine.enabledActions().contains(.waitOpen))
    }

    @Test("step takes an owned member's turn only once it can complete")
    func ownedStepAgreesWithCheck() throws {
        var machine = try PendingOwnedMember.Machine.makeMachine()
        #expect(try machine.successors().map(\.action) == [.unlock])
        try machine.step(.unlock)
        // Now the member's turn can complete, and it is the only move.
        let turns = try machine.successors().map(\.action)
        #expect(turns.count == 1 && !turns.contains(.unlock), "\(turns)")
        if let turn = turns.first { try machine.step(turn) }
        let after = try machine.successors().map(\.action)
        #expect(!after.contains { turns.contains($0) }, "\(after)")
    }

    @Test("A pending turn whose only change is an output is a step")
    func outputOnlyPendingIsAStep() async throws {
        let report = try await #check(PendingAnnouncementListener.self)
        #expect(report.outcome == .held)
    }
}
