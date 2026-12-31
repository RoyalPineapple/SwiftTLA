import SwiftTLA
@testable import CheckFixtures
import Testing

/// A running model takes a step that makes a choice on its own struct, in place: a refused run wrote nothing, so the run
/// tries the next value. Every step it takes is one the check took.
struct InPlacePickTests {
    @Test("An owned input sees a choice through two members and commits just the accepted binding")
    func typedInputPicksInItsGrandchild() throws {
        #expect(DiceTray._inputCanChoose)
        #expect(PickingHall._inputCanChoose)
        #expect(BellCounter._inputCanChoose)
        #expect(!CheckFixtures.Outer._inputCanChoose)
        var hall = PickingHall()
        try hall.step(.enter)
        #expect(hall.doors.opened == 2)
        #expect(throws: Refusal.self) { try hall.step(.enter) }
        #expect(hall.doors.opened == 2)
        var tray = DiceTray()
        for round in 1...2 {
            try tray.step(.serve)
            #expect(tray.served == round && tray.cup.rounds == round)
            #expect(tray.cup.dice.face != 2)
        }
        let last = tray.cup.dice.face
        #expect(throws: Refusal.self) { try tray.step(.serve) }
        #expect(tray.served == 2 && tray.cup.rounds == 2 && tray.cup.dice.face == last)
    }

    @Test("a refused value is skipped and every allowed value is reached, each a step the check took")
    func refusedValueIsSkipped() throws {
        let start = try BlockedRoll(configuredWith: .init())
        let checked = Set(try start.successors(for: .roll).map(\.value))
        #expect(checked == [1, 3])
        var taken: Set<Int> = []
        for seed in UInt64(0)..<100 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.roll, using: &generator)
            taken.insert(machine.value)
        }
        #expect(taken == checked)
    }

    @Test("a holder's own step that picks a member's refused step takes the other one, and sends never throw")
    func holderTakesTheOtherBranch() throws {
        let start = try _CheckedSubject<PickingHall>(configuredWith: .init())
        #expect(try start.successors().filter { $0.action == .enter }.count == 1)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.enter, using: &generator)
            #expect(try machine.successors().filter { $0.action == .enter }.isEmpty)
            var unseeded = start
            try unseeded.send(.enter)
        }
        var stepped = start
        try stepped.step(.enter)
    }

    @Test("a member's process turn that picks runs in place: every run ends in a state the check reaches")
    func memberTurnPicks() throws {
        let start = try _CheckedSubject<DiceDesk>(configuredWith: .init())
        let reached = try reached(from: start)
        // The desk can ring before or after either accepted roll.
        let states = try reached.map { snapshot in
            let desk = try snapshot._systemModelForStep()
            return [desk.rings, desk.worker.rolled]
        }
        #expect(states.sorted { $0.lexicographicallyPrecedes($1) } == [[0, 0], [0, 1], [0, 3], [1, 0], [1, 1], [1, 3]])
        for seed in UInt64(0)..<100 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.ring, using: &generator)
            let desk = try machine._systemModelForStep()
            #expect(desk.rings == 1 && [1, 3].contains(desk.worker.rolled))
            #expect(reached.contains(machine.snapshot))
        }
    }

    /// Every state a check reaches from `start`.
    func reached<Machine: StateMachine>(
        from start: Machine,
        inspect: (Machine, [(action: Machine.Action, machine: Machine)]) throws -> Void = { _, _ in }
    ) throws -> Set<Machine.Identity> {
        var reached: Set<Machine.Identity> = [start.snapshot]
        var frontier = [start]
        while let machine = frontier.popLast() {
            let row = try machine.successors()
            try inspect(machine, row)
            for next in row where reached.insert(next.machine.snapshot).inserted {
                frontier.append(next.machine)
            }
        }
        return reached
    }

    @Test("a looping turn that picks and comes back to the same place with a write is a step, not a still step")
    func loopWithWriteIsAStep() throws {
        let start = try _CheckedSubject<LoopWriterDesk>(configuredWith: .init())
        let reached = try reached(from: start)
        // Ringing is independent of every intermediate writer count.
        let states = try reached.map { snapshot in
            let desk = try snapshot._systemModelForStep()
            return [desk.rings, desk.writer.count]
        }
        let expected = (0...1).flatMap { rings in (0...3).map { [rings, $0] } }
        #expect(states.sorted { $0.lexicographicallyPrecedes($1) } == expected)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.ring, using: &generator)
            let desk = try machine._systemModelForStep()
            #expect(desk.rings == 1 && desk.writer.count == 3)
            #expect(reached.contains(machine.snapshot))
        }
    }

    @Test("a looping turn that picks and comes back to the same place with only an output is a step")
    func loopWithOutputIsAStep() throws {
        let start = try _CheckedSubject<LoopBellDesk>(configuredWith: .init())
        let reached = try reached(from: start) { source, row in
            let before = try source.snapshot._systemModelForStep()
            let rings = row.filter { $0.action == .ring }
            #expect(rings.count == (before.rings == 0 ? 1 : 0))
            for move in rings {
                let after = try move.machine.snapshot._systemModelForStep()
                #expect(after.rings == 1 && after.heard == before.heard && after.last == before.last)
            }
        }
        let states = try reached.map { snapshot in
            let desk = try snapshot._systemModelForStep()
            return [desk.rings, desk.heard, desk.last]
        }
        let tones = [[0, 0], [1, 1], [1, 2], [2, 1], [2, 2]]
        let expected = (0...1).flatMap { rings in tones.map { [rings] + $0 } }
        #expect(states.sorted { $0.lexicographicallyPrecedes($1) } == expected)
    }

    @Test("a holder's action that picks and calls a member's picking action runs: every run ends in a state the check reaches")
    func holderPicksAndCallsAPickingMember() throws {
        let start = try _CheckedSubject<BettingTable>(configuredWith: .init())
        let reached = try reached(from: start)
        #expect(reached.count == 9, "reached \(reached.count)")
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            try machine.send(.play, using: &generator)
            try machine.send(.play, using: &generator)
            #expect(reached.contains(machine.snapshot))
        }
    }

    /// Sends `input` `times` times from the start under 50 seeds, and expects every run to end in a state the check
    /// reaches. A send that a pick reached outside the holder's own body used to trap.
    func runsStayInTheCheck<Machine: LiveMachine>(
        _ start: Machine, _ input: Machine.Action, times: Int, states: Int
    ) throws {
        let reached = try reached(from: start)
        #expect(reached.count == states, "reached \(reached.count)")
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            for _ in 0..<times { _ = try machine.send(input, using: &generator) }
            #expect(reached.contains(machine.snapshot))
        }
    }

    @Test("a holder's action whose member picks runs in place")
    func memberPicks() throws {
        try runsStayInTheCheck(_CheckedSubject<DiceCup>(configuredWith: .init()), .shake, times: 2, states: 5)
    }

    @Test("a holder's action whose member's member picks runs in place")
    func memberOfAMemberPicks() throws {
        try runsStayInTheCheck(_CheckedSubject<DiceTray>(configuredWith: .init()), .serve, times: 2, states: 5)
    }

    @Test("a holder's action whose helper picks runs in place")
    func helperPicks() throws {
        try runsStayInTheCheck(_CheckedSubject<HelperPicker>(configuredWith: .init()), .go, times: 1, states: 7)
    }

    @Test("a holder's action whose output method picks runs in place")
    func outputMethodPicks() throws {
        try runsStayInTheCheck(_CheckedSubject<BellCounter>(configuredWith: .init()), .press, times: 2, states: 6)
    }

    @Test("runToCompletion takes a turn that picks in place, skipping the refused value")
    func runToCompletionPicks() throws {
        var rolled: Set<Int> = []
        for _ in 0..<64 {
            var machine = try DiceWorker(configuredWith: .init())
            _ = try machine.runToCompletion(maximumSteps: 4)
            rolled.insert(machine.rolled)
        }
        #expect(rolled == [1, 3])
    }

    @Test("a step that may send on a full wire waits, in the check and the app alike")
    func fullWireHoldsAPick() throws {
        let start = try _CheckedSubject<WireFeeder>(configuredWith: .init())
        let full = try #require(try start.successors().first { $0.action == .poke }?.machine)
        // `go` may send one message, so it waits until the wire has room for one, whatever value its `#oneOf` takes.
        #expect(try full.successors().filter { $0.action == .go }.isEmpty)
        for seed in UInt64(0)..<50 {
            var generator = SeededGenerator(state: seed)
            var sent = full
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "A wire this step can send on is full")) {
                try sent.send(.go, using: &generator)
            }
            #expect(sent.snapshot == full.snapshot)
        }
    }
}
