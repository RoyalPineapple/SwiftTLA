import SwiftTLA
import Testing

/// A running model takes a step that makes a choice on its own struct, in place: a refused run wrote nothing, so the run
/// tries the next value. Every step it takes is one the check took.
struct InPlacePickTests {
    @Test("a refused value is skipped and every allowed value is reached, each a step the check took")
    func refusedValueIsSkipped() throws {
        let start = try BlockedRoll.Machine.makeMachine()
        let checked = Set(try start.successors(for: .roll).map(\.state.value))
        #expect(checked == [1, 3])
        var taken: Set<Int> = []
        for seed in UInt64(0)..<100 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.roll, using: &generator)
            taken.insert(machine.state.value)
        }
        #expect(taken == checked)
    }

    @Test("a holder's own step that picks a member's refused step takes the other one, and sends never throw")
    func holderTakesTheOtherBranch() throws {
        let start = try PickingHall.Machine.makeMachine()
        #expect(try start.successors(for: .enter).count == 1)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.enter, using: &generator)
            #expect(try machine.successors(for: .enter).isEmpty)
            var unseeded = start
            try unseeded.send(.enter)
        }
        var stepped = start
        try stepped.step(.enter)
    }

    @Test("a member's process turn that picks runs in place: every run ends in a state the check reaches")
    func memberTurnPicks() throws {
        let start = try DiceDesk.Machine.makeMachine()
        var reached: Set<DiceDesk.Machine.Snapshot> = [start.snapshot]
        var frontier = [start]
        while let machine = frontier.popLast() {
            for next in try machine.successors() where reached.insert(next.machine.snapshot).inserted {
                frontier.append(next.machine)
            }
        }
        #expect(reached.count == 6)
        for seed in UInt64(0)..<100 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.ring, using: &generator)
            #expect(reached.contains(machine.snapshot))
        }
    }

    /// Every state a check reaches from `start`.
    func reached<Machine: StateMachine>(from start: Machine) throws -> Set<Machine.Snapshot> {
        var reached: Set<Machine.Snapshot> = [start.snapshot]
        var frontier = [start]
        while let machine = frontier.popLast() {
            for next in try machine.successors() where reached.insert(next.machine.snapshot).inserted {
                frontier.append(next.machine)
            }
        }
        return reached
    }

    @Test("a looping turn that picks and comes back to the same place with a write is a step, not a still step")
    func loopWithWriteIsAStep() throws {
        let start = try LoopWriterDesk.Machine.makeMachine()
        let reached = try reached(from: start)
        #expect(reached.count == 8)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.ring, using: &generator)
            #expect(reached.contains(machine.snapshot))
        }
    }

    @Test("a looping turn that picks and comes back to the same place with only an output is a step")
    func loopWithOutputIsAStep() throws {
        let start = try LoopBellDesk.Machine.makeMachine()
        let reached = try reached(from: start)
        #expect(reached.count == 10)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.ring, using: &generator)
            #expect(reached.contains(machine.snapshot))
        }
    }

    @Test("runToCompletion takes a turn that picks in place, skipping the refused value")
    func runToCompletionPicks() throws {
        var rolled: Set<Int> = []
        for _ in 0..<64 {
            var machine = try DiceWorker.Machine.makeMachine()
            _ = try machine.runToCompletion(maximumSteps: 4)
            rolled.insert(machine.state.rolled)
        }
        #expect(rolled == [1, 3])
    }

    @Test("a pick a full wire refuses after the step is skipped, as the check skips it")
    func fullWireRefusesAPick() throws {
        let start = try WireFeeder.Machine.makeMachine()
        let full = try #require(try start.successors().first { $0.action == .poke }?.machine)
        let checked = try full.successors().filter { $0.action == .go }.map(\.machine.snapshot)
        #expect(checked.count == 1)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var sent = full
            try sent.send(.go, using: &generator)
            #expect(checked == [sent.snapshot])
            var stepped = full
            try stepped.step(.go, using: &generator)
            #expect(checked == [stepped.snapshot])
        }
    }
}
