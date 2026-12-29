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
        let start = try ReviewDiceTable.Interleaving.makeMachine()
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
        let start = try ReviewDiceDesk.Interleaving.makeMachine()
        let states = try reachable(from: start)
        for seed in 0..<40 {
            var generator = ReviewSeededGenerator(state: UInt64(seed))
            var machine = start
            _ = try? machine.send(.ring, using: &generator)
            #expect(states.contains(machine.snapshot), "seed \(seed)")
            #expect(try machine._systemModel().worker.rolled != 2)
        }
    }

    @Test("A holder's input waits while a member cycles without saying anything, as the check does")
    func silentMemberCycleIsNotQuiet() throws {
        let start = try ReviewPanel.Interleaving.makeMachine()
        let states = try reachable(from: start)
        var machine = start
        #expect(throws: MachineRunError.stillRunning(steps: SystemScheduling.maximumInsideSteps())) {
            try machine.send(.press)
        }
        #expect(states.contains(machine.snapshot))
        #expect(try machine._systemModel().n == 0)
    }

    @Test("A holder's input refused after silent member turns is refused once, at the state after the turns")
    func refusedAfterSilentTurns() throws {
        let start = try ReviewWalkHall.Interleaving.makeMachine()
        let states = try reachable(from: start)
        // The input's own guard already refuses at startup. No turn may be committed here.
        var early = start
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "w.s == 1 does not hold")) {
            try early.send(.press)
        }
        #expect(early.snapshot == start.snapshot)

        // After a, the guard passes. The busy walker must take b first, then the input must refuse.
        var machine = try #require(try start.successors().first { try $0.machine._systemModel().w.s == 1 }).machine
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "w.s == 1 does not hold")) {
            try machine.send(.press)
        }
        #expect(states.contains(machine.snapshot))
        let after = try machine._systemModel()
        #expect(after.w.s == 2)
        #expect(after.n == 0)
    }
}
