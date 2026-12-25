@testable import SwiftTLA
import Testing

/// A send to a copy whose inbox is full waits, in the app as in the check: the step does not run until the copy takes
/// a message (break-test H_Poke: `add(id)` inserts a copy, `poke(id)` sends it one ring, inbox capacity 1). Before,
/// the holder took the step and the run stopped with `noRoomForCopy` on `add, poke, poke`.
@Suite("A send to a full copy waits for room", .timeLimit(.minutes(1)))
struct LinkedCopyRoomTests {
    enum Ring: Hashable, Sendable { case ring }
    enum Done: Hashable, Sendable { case done }

    /// A copy that answers each ring.
    struct Copy: _LinkedModel, Hashable {
        var rung = 0
        var _said: [Done] = []
        func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
        static var _strong: Bool { false }
        static func _sends(_ turn: Never) -> LinkSlots {}
        static func _sends(_ input: Ring) -> LinkSlots { LinkSlots([1]) }
        static func _port(_ said: Done) -> Int { 0 }
        mutating func _take(_ turn: Never) -> Bool {}
        mutating func _apply(_ input: Ring) -> Bool {
            rung += 1
            _said.append(.done)
            return true
        }
    }

    enum Input: Hashable, Sendable { case add(Int), poke(Int), done(Int) }
    enum Said: Hashable, Sendable { case send(Int, Ring), removed(Int) }

    /// H_Poke, written as the generated holder runs it: `poke` asks for room before it writes, as the door's send does.
    struct Holder: _LinkedModel, Hashable {
        var ms: [Int: Copy] = [:]
        var heard = 0
        var echoes = false
        var _said: [Said] = []
        func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
        static var _strong: Bool { false }
        static func _sends(_ turn: Never) -> LinkSlots {}
        static func _sends(_ input: Input) -> LinkSlots {
            switch input {
            case .add: .none
            case .poke, .done: LinkSlots([0, 1])
            }
        }
        static func _port(_ said: Said) -> Int { 1 }
        mutating func _take(_ turn: Never) -> Bool {}
        mutating func _apply(_ input: Input) -> Bool {
            switch input {
            case .add(let id):
                guard ms[id] == nil else { return false }
                ms[id] = Copy()
            case .poke(let id):
                guard ms[id] != nil, LinkCopyRoom.admits("ms", copy: AnyHashable(id)) else { return false }
                _said.append(.send(id, .ring))
            case .done(let id):
                heard += 1
                // G_PingT: the handler answers each `done` with another ring, asking for room first.
                if echoes {
                    guard LinkCopyRoom.admits("ms", copy: AnyHashable(id)) else { return false }
                    _said.append(.send(id, .ring))
                }
            }
            return true
        }
    }

    /// Runs the holder on its actor with `inputs`, copies' inboxes and outboxes holding one message each.
    static func run(_ holder: Holder, _ inputs: [Input]) async -> (stop: LinkStop?, heard: Int) {
        let system = LinkSystem()
        let actor = LinkedActor(holder, name: "top", system: system)
        let app = Mailbox<Input>(capacity: inputs.count, in: system)
        var woken = LinkWoken()
        for input in inputs { app.commit(input, into: &woken) }
        let away = Mailbox<Said>(capacity: 1, in: system)
        let copies = LinkCopies<Holder>(
            port: 1, role: "ms", capacity: 1, in: system, held: { $0.ms },
            carries: { said in
                switch said {
                case .send(let id, let ring): .send(id, ring)
                case .removed(let id): .remove(id)
                }
            },
            delivers: { id, _ in Input.done(id) })
        await actor.connect(inboxes: [LinkInbox(app)], ports: [LinkPort(away) { $0 }, .copies(in: system)],
                            copies: [copies])
        actor.start()
        do throws(LinkStop) {
            try await system.settle()
        } catch {
            return (error, await actor.model.heard)
        }
        return (nil, await actor.model.heard)
    }

    @Test func aSecondPokeWaitsForTheCopyToTakeTheFirst() async {
        for _ in 0..<300 {
            let run = await Self.run(Holder(), [.add(1), .poke(1), .poke(1)])
            #expect(run.stop == nil, "The run stopped: \(String(describing: run.stop))")
            #expect(run.heard == 2)
        }
    }

    /// G_PingT: a handler that sends to a copy with no room, which can only make room by sending to the handler, does
    /// not take the copy's output. The check finds it (NoUnacceptedMessage), and the run stops by name.
    @Test func aCircleOfRoomWaitsStopsTheRun() async {
        var holder = Holder()
        holder.echoes = true
        for _ in 0..<100 {
            let run = await Self.run(holder, [.add(1), .poke(1), .poke(1)])
            guard case .unacceptedMessage(model: "top")? = run.stop else {
                Issue.record("The run did not stop on the refused output: \(String(describing: run.stop))")
                return
            }
        }
    }
}
