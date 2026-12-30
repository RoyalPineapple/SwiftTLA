@testable import CheckFixtures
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
        var machine = try _CheckedSubject<PendingOwnedMember>(configuredWith: .init())
        #expect(try machine.enabledActions() == [.unlock])
        try machine.send(.unlock)
        // The door is open: its own `#when(!open)` refuses a second unlock.
        #expect(throws: GeneratedMachineError.self) { try machine.send(.unlock) }
    }

    @Test("send returns while a lone process waits at .pending")
    func loneWaitReturnsFromSend() throws {
        var machine = try PendingLoneWait(configuredWith: .init())
        try machine.send(.poke)
        #expect(machine.pokes == 1)
        try machine.send(.unlock)
        try machine.send(.poke)
        #expect(machine.pokes == 2)
        #expect(machine.open)
    }

    @Test("step refuses a lone waiting turn, as the checker has no successor for it")
    func loneStepAgreesWithCheck() throws {
        var machine = try PendingLoneWait(configuredWith: .init())
        #expect(try !machine.enabledActions().contains(.waitOpen))
        #expect(throws: GeneratedMachineError.self) { try machine.step(.waitOpen) }
        try machine.step(.unlock)
        #expect(try machine.enabledActions().contains(.waitOpen))
        try machine.step(.waitOpen)
        #expect(try !machine.enabledActions().contains(.waitOpen))
    }

    @Test("step takes an owned member's turn only once it can complete")
    func ownedStepAgreesWithCheck() throws {
        var machine = try _CheckedSubject<PendingOwnedMember>(configuredWith: .init())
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

    @Test("An output on one branch before .pending makes that path a step: the holder hears it")
    func oneBranchOutputIsAStep() async throws {
        let report = try await #check(PendingHearer.self)
        #expect(report.outcome == .held)
        #expect(report.claims["hears"] == .reached)
        var machine = try _CheckedSubject<PendingHearer>(configuredWith: .init())
        let turns = try machine.successors().map(\.action)
        // A loud wait can still publish ping, and unlock can arrive before it.
        try #require(turns.count == 2 && turns.first == .unlock, "\(turns)")
        var unlocked = machine
        try unlocked.step(.unlock)
        let early = try unlocked._systemModel()
        #expect(early.pinger.open && !early.heard)
        let ping = try #require(turns.last)
        try machine.step(ping)
        let late = try machine._systemModel()
        #expect(!late.pinger.open && late.heard)
        // Repeating the ping changes nothing in the holder.
        #expect(try machine.successors().map(\.action) == [.unlock])
    }

    @Test("A lone wait that outputs on one branch: a step while loud, a wait once quiet")
    func lonePartialOutput() async throws {
        // While loud, the wait says `ping` on every turn: a step for ever, so the model never goes idle.
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(PendingHalfOutput.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("PendingHalfOutput never goes idle") }
        }
        #expect(report?.outcome == SwiftTLATesting.CheckReport.Outcome.neverIdle)
        // TLC on the export finds the same seven states (`PendingTurnTLCTests`).
        #expect(report?.distinctStates == 7)
        #expect(report?.transitions == 13)
    }

    @Test("An owned member looping on a step that changes nothing leaves the holder's input open")
    func ownedLoopLeavesInputsOpen() async throws {
        let report = try await #check(LoopingOwnedMember.self)
        #expect(report.outcome == .held)
        #expect(report.claims["opened"] == .reached)
        #expect(report.distinctStates == 3)
    }

    @Test("A loop turn that only clears the requests is no fair step")
    func clearingRequestsIsNoFairStep() async throws {
        let report = try await #check(LoopAfterOutput.self)
        #expect(report.outcome == .held)
        #expect(report.claims["finishes"] == .held)
    }
}
