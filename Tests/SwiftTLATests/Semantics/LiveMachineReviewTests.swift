@testable import SwiftTLA
@testable import CheckFixtures
import Testing

/// Cases from soundness reviews of the app's entry points: what `send` leaves must be a state the check reaches.
struct LiveMachineReviewTests {
    /// Every state the check reaches from the model's start.
    func reachable<Machine: StateMachine>(from start: Machine) throws -> Set<Machine.Identity> {
        var seen: Set<Machine.Identity> = [start.snapshot]
        var frontier = [start]
        while let machine = frontier.popLast() {
            for next in try machine.successors().map(\.machine) where seen.insert(next.snapshot).inserted {
                frontier.append(next)
            }
        }
        return seen
    }

    @Test("A holder's input that picks and calls a picking member neither traps nor leaves the check's states")
    func holderPicksAndCallsPickingMember() throws {
        let start = try _CheckedSubject<ReviewDiceTable>(configuredWith: .init())
        let states = try reachable(from: start)
        for seed in 0..<40 {
            var generator = ReviewSeededGenerator(state: UInt64(seed))
            var machine = start
            for _ in 0..<2 {
                _ = try? machine.send(.play, using: &generator)
                #expect(states.contains(machine.snapshot), "seed \(seed)")
            }
        }
    }

    @Test("A held member's process turn that picks neither traps nor leaves the check's states")
    func heldMemberTurnPicks() throws {
        let start = try _CheckedSubject<ReviewDiceDesk>(configuredWith: .init())
        let states = try reachable(from: start)
        for seed in 0..<40 {
            var generator = ReviewSeededGenerator(state: UInt64(seed))
            var machine = start
            _ = try? machine.send(.ring, using: &generator)
            #expect(states.contains(machine.snapshot), "seed \(seed)")
            #expect(try machine._systemModel().worker.rolled != 2)
        }
    }

    @Test("The accepted input survives a silent member cycle that exceeds the step limit")
    func silentMemberCycleIsNotQuiet() throws {
        let start = try _CheckedSubject<ReviewPanel>(configuredWith: .init())
        let states = try reachable(from: start)
        var machine = start
        #expect(throws: MachineRunError.stillRunning(steps: SystemScheduling.maximumInsideSteps())) {
            try machine.send(.press)
        }
        #expect(states.contains(machine.snapshot))
        #expect(try machine._systemModel().n == 1)
        #expect(try machine.violatedInvariants(checking: [.neverPressed], atLevel: 1) == [.neverPressed])
    }

    @Test("Only the gap between a and b admits press, and a send commits it exactly once")
    func pressBetweenSilentTurns() throws {
        let start = try _CheckedSubject<ReviewWalkHall>(configuredWith: .init())
        // The input's own guard already refuses at startup. No turn may be committed here.
        var early = start
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "w.s == 1 does not hold")) {
            try early.send(.press)
        }
        #expect(early.snapshot == start.snapshot)

        // Repeating press before b is legal, so the complete graph is unbounded.
        // Match the exact checked path a → press → b, including the final frame.
        var machine = try #require(try start.successors().first { try $0.machine._systemModel().w.s == 1 }).machine
        let accepted = try #require(try machine.successors().first { $0.action == .press }).machine
        let expected = try #require(try accepted.successors().first { try $0.machine._systemModel().w.s == 2 }).machine
        try machine.send(.press)
        #expect(machine.snapshot == expected.snapshot)
        let after = try machine._systemModel()
        #expect(after.w.s == 2 && after.n == 1)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "w.s == 1 does not hold")) {
            try machine.send(.press)
        }
        #expect(machine.snapshot == expected.snapshot)
    }
}
