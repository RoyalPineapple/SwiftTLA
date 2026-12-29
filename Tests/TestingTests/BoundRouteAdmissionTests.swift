@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct BoundRouteAdmissionTests {
    @Test("The quiet and loud calls both wait for the full handler, but only the loud call enqueues")
    func wholeHandler() throws {
        typealias Machine = RoomDoor.Interleaving
        var door = try Machine.makeMachine()
        for input in [Machine.Action.ring, .warn] {
            #expect(RoomDoor._SwiftTLASystem._sends(input) == LinkSlots([0, 2, 1]))
        }

        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.pending.count) == [2, 1])
        let waiting = door.snapshot
        for input in [Machine.Action.ring, .warn] {
            #expect(try !door.isEnabled(input))
            #expect(try door._liveInputOutcomes(input).isEmpty)
            #expect(throws: GeneratedMachineError.self) { try door.step(input) }
            #expect(door.snapshot == waiting)
        }

        try door.step(.deliver_self__send_first)
        let exact = door.snapshot
        #expect(exact.queues.map(\.pending.count) == [1, 1])
        #expect(try door._liveInputOutcomes(.ring).count == 1)
        try door.step(.ring)
        #expect(door.snapshot == exact)
        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.pending.count) == [3, 2])

        // Fill only the second inbox, leaving room for two in the first.
        for _ in 0..<3 { try door.step(.deliver_self__send_first) }
        try door.step(.warn)
        try door.step(.deliver_self__send_first)
        let full = door.snapshot
        #expect(full.queues.map(\.pending.count) == [1, 3])
        #expect(try !door.isEnabled(.ring))
        #expect(try door._liveInputOutcomes(.ring).isEmpty)
        #expect(door.snapshot == full)
        try door.step(.deliver_self__send_second)
        #expect(try door.isEnabled(.ring))
        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.pending.count) == [3, 3])
    }

    @Test("Binding both ports to one inbox merges alternatives before reserving room")
    func sameDestination() throws {
        #expect(RoomHall._SwiftTLASystem._sends(.ring) == LinkSlots([0, 2]))
        var hall = try RoomHall.Interleaving.makeMachine()
        try hall.step(.ring)
        let waiting = hall.snapshot
        #expect(waiting.queues.map(\.pending.count) == [2])
        #expect(try !hall.isEnabled(.ring))
        #expect(try hall._liveInputOutcomes(.ring).isEmpty)
        #expect(throws: GeneratedMachineError.self) { try hall.step(.ring) }
        #expect(hall.snapshot == waiting)

        try hall.step(.deliver_self__send_sink)
        #expect(hall.snapshot.queues.map(\.pending.count) == [1])
        #expect(try hall.isEnabled(.ring))
        let exact = try #require(hall._liveInputOutcomes(.ring).first)
        try hall.step(.ring)
        #expect(hall.snapshot == exact.machine.snapshot)
        #expect(hall.snapshot.queues.map(\.pending.count) == [3])
    }

    @Test("With distinct bindings the quiet call actually sends twice to the first port")
    func separateDestinations() throws {
        let input = RoomSwitchboard._Input._action(.ring)
        #expect(RoomSwitchboard._sends(input) == LinkSlots([0, 2, 1]))
        #expect(RoomSplitHall._SwiftTLASystem._sends(.ring) == LinkSlots([0, 2, 1]))
        var hall = try RoomSplitHall.Interleaving.makeMachine()
        try hall.step(.ring)
        #expect(hall.snapshot.queues.map(\.pending.count) == [2, 0])
        #expect(try !hall.isEnabled(.ring))
        try hall.step(.deliver_self__send_first)
        #expect(try hall.isEnabled(.ring))
        try hall.step(.ring)
        #expect(hall.snapshot.queues.map(\.pending.count) == [3, 0])
    }

    @Test("Room is checked before invoking the sender, even when the sender would fail")
    func roomBeforeCall() throws {
        var machine = try RoomBeforeCall.Interleaving.makeMachine()
        try machine.step(.post)
        let full = machine.snapshot
        #expect(full.queues.map(\.pending.count) == [1])
        let assertions = _AuthoredAssertions(sites: [])
        try _checkingAssertions(assertions) {
            let enabled = try machine.isEnabled(.post)
            let inputs = try machine.enabledActions()
            let outcomes = try machine._liveInputOutcomes(.post)
            #expect(!enabled)
            #expect(inputs.isEmpty)
            #expect(outcomes.isEmpty)
        }
        #expect(machine.snapshot == full)
        try machine.step(.deliver_self__send_sink)
        do {
            try _checkingAssertions(assertions) { _ = try machine.isEnabled(.post) }
            Issue.record("Draining must admit the call and reach its assertion")
        } catch NativeMachineEvaluationError.assertionFailed(let place, _) {
            #expect(place.contains("BoundRouteAdmissionFixtures.swift"))
        }
    }

    @Test("Equal FIFO states preserve both physical send orders, including duplicate sends")
    func postsInBindingOrder() throws {
        let start = try OrderedPosts.Interleaving.makeMachine()
        let row = try start.observedTurns()
        try #require(row.count == 2)
        #expect(row[0].machine.snapshot == row[1].machine.snapshot)
        let initial = try #require(try start._recordedTurn(nil, from: nil, to: start.snapshot))
        let turns = try row.map { occurrence in
            try #require(try start._recordedTurn(occurrence.action, from: start.snapshot,
                                                 to: occurrence.machine.snapshot, receipt: occurrence.receipt))
        }
        #expect(turns.map { $0.choice?.taken } == [[0], [1]])
        #expect(turns.map { $0.events.queued.map(\.receiver) } == [
            ["second", "first", "first"], ["first", "second", "first"]
        ])
        typealias Replay = SystemReplay<OrderedPosts._SwiftTLASystem>
        for turn in turns {
            #expect(turn.events.pending.map(\.receiver) == ["first", "first", "second"])
            let replay = try Replay(configuration: start.configuration, turns: [initial, turn], cycleStart: nil, property: .noPost)
            var subject = replay.start
            try replay.run(&subject)
            #expect(subject.snapshot == row[0].machine.snapshot)
        }
        var wrong = turns[0]
        wrong.choice = turns[1].choice
        let replay = try Replay(configuration: start.configuration, turns: [initial, wrong], cycleStart: nil, property: .noPost)
        var subject = replay.start
        do {
            try replay.run(&subject)
            Issue.record("Replay substituted a different ordering of the same three sends")
        } catch CounterexampleReplayError.turnMismatch(let step) {
            #expect(step == 1)
            #expect(subject.snapshot == start.snapshot)
        }
    }
}
