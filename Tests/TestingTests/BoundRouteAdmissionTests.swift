@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct BoundRouteAdmissionTests {
    @Test("The quiet and loud calls both wait for the full handler, but only the loud call enqueues")
    func wholeHandler() throws {
        typealias Machine = RoomDoor.Machine
        var door = try Machine.makeMachine()
        for input in [Machine.Action.ring, .warn] {
            #expect(RoomDoor._SwiftTLASystem._mostSends(input) == ["first": 2, "second": 1])
        }

        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.count) == [2, 1])
        let waiting = door.snapshot
        for input in [Machine.Action.ring, .warn] {
            #expect(try !door.isEnabled(input))
            #expect(try door._liveInputOutcomes(input).isEmpty)
            #expect(throws: GeneratedMachineError.self) { try door.step(input) }
            #expect(door.snapshot == waiting)
        }

        try door.step(.deliver_self__send_first)
        let exact = door.snapshot
        #expect(exact.queues.map(\.count) == [1, 1])
        #expect(try door._liveInputOutcomes(.ring).count == 1)
        try door.step(.ring)
        #expect(door.snapshot == exact)
        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.count) == [3, 2])

        // Fill only the second inbox, leaving room for two in the first.
        for _ in 0..<3 { try door.step(.deliver_self__send_first) }
        try door.step(.warn)
        try door.step(.deliver_self__send_first)
        let full = door.snapshot
        #expect(full.queues.map(\.count) == [1, 3])
        #expect(try !door.isEnabled(.ring))
        #expect(try door._liveInputOutcomes(.ring).isEmpty)
        #expect(door.snapshot == full)
        try door.step(.deliver_self__send_second)
        #expect(try door.isEnabled(.ring))
        try door.step(.warn)
        #expect(door.snapshot.queues.map(\.count) == [3, 3])
    }

    @Test("Binding both ports to one inbox merges alternatives before reserving room")
    func sameDestination() throws {
        #expect(RoomHall._SwiftTLASystem._mostSends(.ring) == ["sink": 2])
        var hall = try RoomHall.Machine.makeMachine()
        try hall.step(.ring)
        let waiting = hall.snapshot
        #expect(waiting.queues.map(\.count) == [2])
        #expect(try !hall.isEnabled(.ring))
        #expect(try hall._liveInputOutcomes(.ring).isEmpty)
        #expect(throws: GeneratedMachineError.self) { try hall.step(.ring) }
        #expect(hall.snapshot == waiting)

        try hall.step(.deliver_self__send_sink)
        #expect(hall.snapshot.queues.map(\.count) == [1])
        #expect(try hall.isEnabled(.ring))
        let exact = try #require(hall._liveInputOutcomes(.ring).first)
        try hall.step(.ring)
        #expect(hall.snapshot == exact.machine.snapshot)
        #expect(hall.snapshot.queues.map(\.count) == [3])
    }

    @Test("With distinct bindings the quiet call actually sends twice to the first port")
    func separateDestinations() throws {
        let input = RoomSwitchboard._linkedInput(.ring)
        #expect(RoomSwitchboard._sends(input) == LinkSlots([0, 2, 1]))
        #expect(RoomSplitHall._SwiftTLASystem._mostSends(.ring) == ["first": 2, "second": 1])
        var hall = try RoomSplitHall.Machine.makeMachine()
        try hall.step(.ring)
        #expect(hall.snapshot.queues.map(\.count) == [2, 0])
        #expect(try !hall.isEnabled(.ring))
        try hall.step(.deliver_self__send_first)
        #expect(try hall.isEnabled(.ring))
        try hall.step(.ring)
        #expect(hall.snapshot.queues.map(\.count) == [3, 0])
    }
}
