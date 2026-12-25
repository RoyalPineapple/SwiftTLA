@testable import SwiftTLA
import Testing

/// Cases from soundness reviews of the app's entry points: what `send` leaves must be a state the check reaches.
struct LiveMachineReviewTests {
    /// Every state the check reaches from the model's start.
    func reachable<Machine: StateMachine>(from start: Machine) throws -> Set<Machine.Snapshot> {
        var seen: Set<Machine.Snapshot> = [start.snapshot]
        var frontier = [start]
        while let machine = frontier.popLast() {
            for next in try machine.successors().map(\.machine) where seen.insert(next.snapshot).inserted {
                frontier.append(next)
            }
        }
        return seen
    }

    @Test("An owner's own step that calls its member keeps the call when an app sends an input")
    func ownStepKeepsMemberCall() throws {
        var machine = try ReviewLiveRinger.Machine.makeMachine()
        try machine.send(.poke)
        let model = try machine._systemModel()
        // TLC never reaches steps 1 with the alarm unrung: the step that counts is the step that rings.
        #expect(model.steps == 1)
        #expect(model.alarm.rung)
        #expect(model.pokes == 1)
    }

    @Test("A holder's input that picks and calls a picking member neither traps nor leaves the check's states")
    func holderPicksAndCallsPickingMember() throws {
        let start = try ReviewDiceTable.Machine.makeMachine()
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
        let start = try ReviewDiceDesk.Machine.makeMachine()
        let states = try reachable(from: start)
        for seed in 0..<40 {
            var generator = ReviewSeededGenerator(state: UInt64(seed))
            var machine = start
            _ = try? machine.send(.ring, using: &generator)
            #expect(states.contains(machine.snapshot), "seed \(seed)")
            #expect(try machine._systemModel().worker.rolled != 2)
        }
    }
}
