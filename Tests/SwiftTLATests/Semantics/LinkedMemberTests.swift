import Foundation
@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACompiler
import Testing
import enum SwiftTLAGateCore.GateRule

/// `@Linked` members: what is sent through a linked member's door, and what it answers, is in flight. The run of an
/// input does not deliver it; a `MachineActor` delivers it afterwards, and lets other inputs in between. The check
/// takes every input at every state.
struct LinkedMemberTests {
    @Test("A linked member defers its incoming messages and its own steps, at any depth")
    func linkedRunners() throws {
        // The doorbell's wires: the chime's outputs (1), taken by the doorbell, and its door (2), taken by
        // the chime's. The bell is owned: it has no wire.
        #expect(try _CheckedSubject<LinkedDoorbell>(configuredWith: .init()).layout.runners == [[2]])
        #expect(try _CheckedSubject<OwnedDoorbell>(configuredWith: .init()).layout.runners.isEmpty)
        // The house has no wire of its own: its inside steps are its owned member's, numbered from 1.
        #expect(try _CheckedSubject<LinkedDoorbellHouse>(configuredWith: .init()).layout.runners == [[2]])
    }

    @Test("The run of an input leaves a message to a linked member at its door; an owned one hears it in the step")
    func runHoldsInFlight() throws {
        typealias Peer = _CheckedSubject<LinkedDoorbell>
        var order = _TurnOrder()
        try order.execution.begin(inDomain: true)
        let run = MachineRun<Peer>()
        let peer = try run.input(.press, to: Peer(configuredWith: .init())).machine
        try order.execution.commitInput()
        let waiting = try run.take(peer, schedule: &order, actorAdmission: true)
        #expect(waiting == nil && order.execution.committed == 0)
        #expect(try peer._liveState.bell.rings == 1)
        #expect(peer.snapshot.queues.map(\.pending.count) == [0, 1])
        #expect(try peer._liveState.$chime.member.heard == 0)

        var child = try _CheckedSubject<OwnedDoorbell>(configuredWith: .init())
        let outputs = try child.send(.press)
        #expect(outputs == [.chimed(count: 1)])
        #expect(try child._liveState.chime.heard == 1)
        // Two walls in, the press reaches the doorbell's bell, and its ring waits at the door inside the doorbell.
        var house = try _CheckedSubject<LinkedDoorbellHouse>(configuredWith: .init())
        #expect(try house.send(.press) == [.chimed(count: 1)])
    }

    @Test("The parent can take a queued reply on an actor admission while the next linked request waits")
    func parentTakesOnlyReply() throws {
        typealias Peer = _CheckedSubject<LinkedDoorbell>
        var machine = try Peer(configuredWith: .init())
        try machine.step(.press)
        try machine.step(.deliver_self__send_chime)
        #expect(machine.snapshot.queues.map(\.pending.count) == [1, 0])

        var order = _TurnOrder()
        var queues: [[Int]] = []
        var heard: [Peer.Output] = []
        try MachineRun.run(&machine, input: .press, schedule: &order, admitted: true, everyStep: true) { outputs, after in
            queues.append(after.snapshot.queues.map(\.pending.count))
            heard += outputs
        }
        #expect(queues == [[1, 1], [0, 1]])
        #expect(heard == [.chimed(count: 1)])
        #expect(order.execution.committed == 1)

        try MachineRun.run(&machine, input: nil, schedule: &order, entry: .drain, everyStep: true) { outputs, after in
            queues.append(after.snapshot.queues.map(\.pending.count))
            heard += outputs
        }
        #expect(queues == [[1, 1], [0, 1], [1, 0], [0, 0]])
        #expect(heard == [.chimed(count: 1), .chimed(count: 2)])
        #expect(order.execution.committed == 2)
    }

    @Test("A value's send takes the steps in flight too: it has no one else to take them")
    func valueSendDrains() throws {
        var machine = try _CheckedSubject<LinkedDoorbell>(configuredWith: .init())
        #expect(try machine.send(.press) == [.chimed(count: 1)])
        #expect(try machine._liveState.confirmed == 1)
    }

    @Test("The check takes a second press while the first ring is still in flight")
    func checkInterleaves() throws {
        let report = try CheckRequest<_CheckedSubject<LinkedDoorbell>>("peer",
            checking: Set(_CheckedSubject<LinkedDoorbell>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // The hand count. Rings r, rings waiting at the chime's door d, heard h, chime outputs waiting c. The bell's
        // ring is taken inside the press, so r = d + h. Each queue holds one, and a full queue holds back the step that
        // fills it: a press while a ring waits at the door is no step, and the chime hears only when no output of its
        // waits. r = 0: (0,0,0,0). r = 1: the ring at the door, or heard with its output waiting or taken: 3.
        // r = 2: a second ring at the door beside the first heard, its output waiting or taken: 2; both heard, the
        // second output waiting or taken: 2. Eight states.
        #expect(graph.transitions.count == 8, "\(report)")
    }

    @Test("@Linked(capacity: 2) gives the inbox and the outbox two places each: ten states, as TLC counts them")
    func capacityTwo() throws {
        let report = try CheckRequest<_CheckedSubject<RoomyLinkedDoorbell>>("roomy",
            checking: Set(_CheckedSubject<RoomyLinkedDoorbell>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // Eight at capacity 1, and two more: both rings at the door at once, and both outputs waiting at once, which
        // capacity 1 held back. TLC finds 10 distinct states for the same model (project files
        // composed-export/Doorbell.tla, ChimeCapacity == 2); with ChimeCapacity == 1 it finds the 8 above.
        #expect(graph.transitions.count == 10, "\(report)")
        #expect(_CheckedSubject<RoomyLinkedDoorbell>.capacities == [2, 2])
        #expect(_CheckedSubject<LinkedDoorbell>.capacities == [1, 1])
    }

    @Test("An actor delivers what is in flight after the run, hands the peer's outputs to the handler, and settles")
    func actorDelivers() async throws {
        let heard = Locked<[Int]>([])
        let actor = try await LinkedDoorbell.Actor { output, _, _ in
            if case .chimed(let count) = output { heard.withLock { $0.append(count) } }
        }
        // Delivery runs later, so the second press waits until the first ring has left the door:
        // a press while it still waits there is no step (the door holds one).
        try await actor.send(.press)
        try await actor.settle()
        try await actor.send(.press)
        try await actor.settle()
        #expect(heard.withLock { $0 } == [1, 2])
        #expect(try await actor.model.confirmed == 2)
        #expect(try await actor.model.bell.rings == 2)
    }

    @Test("Two arrivals on one actor turn join the same drain before it can park")
    func arrivalsBeforePark() async throws {
        typealias Machine = _CheckedSubject<RoomyLinkedDoorbell>
        func pressTwice(_ actor: isolated Machine.Actor) throws -> Int {
            try actor.send(.press)
            try actor.send(.press)
            return try actor.model.confirmed
        }

        let record = Locked<[CommittedStep<Machine>]>([])
        let actor = try await Machine.Actor(machine: Machine(configuredWith: .init()), observing: { step in
            record.withLock { $0.append(step) }
        }, handler: nil)
        try await actor.settle()
        let confirmed = try await pressTwice(actor)
        #expect(confirmed == 0)
        try await actor.settle()
        let path = record.withLock { $0 }
        #expect(path.map(\.input) == [.press, .press, nil, nil, nil, nil])
        #expect(try await actor.model.confirmed == 2)
        #expect(try await actor.model.deliveries == 2)
    }

    @available(macOS 26, iOS 26, *)
    @Test("An inbox send launched by the final output waits through park and wakes a new drain")
    func arrivalFromLastHandler() async throws {
        typealias Machine = _CheckedSubject<RoomyLinkedDoorbell>
        enum Event { case input, inside, submitted, leaving }
        let events = Locked<[Event]>([])
        let reply = Locked<Task<Void, any Error>?>(nil)
        let actor = try await Machine.Actor(machine: Machine(configuredWith: .init()), observing: { step in
            events.withLock { $0.append(step.input == nil ? .inside : .input) }
        }, handler: { output, _, inbox in
            guard case .chimed(1) = output else { return }
            // Run synchronously to the first suspension. The final handler
            // still owns this actor, so the input cannot commit before park.
            let task = Task.immediateDetached {
                events.withLock { $0.append(.submitted) }
                try await inbox.send(.press)
            }
            reply.withLock { $0 = task }
            events.withLock { $0.append(.leaving) }
        })
        try await actor.settle()
        try await actor.send(.press)
        try await actor.settle()
        let submitted = try #require(reply.withLock { $0 })
        try await submitted.value
        try await actor.settle()
        let sequence = events.withLock { $0 }
        #expect(sequence == [.input, .inside, .inside, .submitted, .leaving, .input, .inside, .inside])
        let final = try await actor.model
        #expect(final.confirmed == 2 && final.deliveries == 2 && final.bell.rings == 2)
    }

    @Test("An arrival racing settlement leaves one checked path and no stranded messages")
    func arrivalDuringSettlement() async throws {
        typealias Machine = _CheckedSubject<RoomyLinkedDoorbell>
        let start = try Machine(configuredWith: .init())
        let record = Locked<[CommittedStep<Machine>]>([])
        let actor = try await Machine.Actor(machine: start, observing: { step in
            record.withLock { $0.append(step) }
        }, handler: nil)
        try await actor.settle()
        try await actor.send(.press)
        // The second input can arrive while a delivery is scheduled or after the first park.
        // Two places let either order commit. Multiple waiters must see the same completion.
        async let first: Void = actor.settle()
        async let second: Void = actor.settle()
        try await actor.send(.press)
        _ = try await (first, second)
        try await actor.settle()

        let path = record.withLock { $0 }
        #expect(path.compactMap(\.input) == [.press, .press])
        #expect(path.count == 6)
        var at = start
        for step in path {
            #expect(step.before == at.snapshot)
            let next = try at.successors().first { move in
                move.machine.snapshot == step.after && (step.input == nil ? !Machine._isInput(move.action) : step.input == move.action)
            }
            at = try #require(next).machine
        }
        #expect(try at.isIdle)
        #expect(try await actor.model.confirmed == 2)
        #expect(try await actor.model.deliveries == 2)
    }

    @Test("Presses sent as fast as they come are each taken or refused as the check allows, never lost")
    func actorUnderLoad() async throws {
        let heard = Locked<[Int]>([])
        let actor = try await RoomyLinkedDoorbell.Actor { output, _, _ in
            if case .chimed(let count) = output { heard.withLock { $0.append(count) } }
        }
        var taken = 0
        for _ in 0..<50 {
            do {
                try await actor.send(.press)
                taken += 1
            } catch GeneratedMachineError.noMatchingSuccessor {
                // The bell has rung twice, or the door is full: the check has no step for the press here either.
            }
            await Task.yield()
        }
        try await actor.settle()
        #expect(taken == 2)
        #expect(heard.withLock { $0 } == [1, 2])
        #expect(try await actor.model.confirmed == 2)
    }

    private static func door(_ own: String) -> String {
        """
        @_spi(Checking) import SwiftTLA
        @TLAModel
        struct Bell {
            @Outputs enum Output { case ring }

            private(set) var rings = 0
            @Action mutating func press() throws { outputs.ring() }
        }
        @TLAModel
        struct Chime {
            private(set) var heard = 0
            @Action mutating func hear() throws { heard += 1 }
        }
        @TLAModel
        struct Door {
            @Owned private(set) var bell = Bell()
            @Linked var chime = Chime()
            private(set) var pokes = 0
            @Action mutating func press() throws { try bell.press() }
            @Outputs(of: \\Self.bell)
            private mutating func bellSaid(_ output: Bell.Output) throws {
                switch output {
                case .ring: try $chime.send(.hear)
                }
            }
            @Invariant var withinLimit: Bool { bell.rings <= pokes + 10 }
        \(own)
        }
        """
    }

    private func diagnostic(_ own: String) -> String? {
        do {
            _ = try CompiledModel(source: Self.door(own), declarationNamed: "Door")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    @Test("The model's own code reaches an owned child directly", arguments: [
        "@Action mutating func poke() throws { pokes += 1; try bell.press() }",
        "@Action mutating func poke() throws { try #when(bell.rings < 2); pokes += 1 }",
    ])
    func ownCodeOwnsChildren(own: String) {
        // The source driver accepts the owned calls before directing the composed model to its machine and formal export.
        let message = diagnostic(own)
        #expect(message?.contains("is a @Linked") != true, "\(message ?? "compiled")")
        let expected = "`CompiledModel` returns one native program. Check the composed system "
            + "through its authored model value. For TLA+ export, use the module gate through `swifttla-export`."
        #expect(message?.contains(expected) == true, "\(message ?? "compiled")")
    }

    @Test("The model's own code cannot call or read a peer: it goes through the front door", arguments: [
        "@Action mutating func poke() throws { pokes += 1; try chime.hear() }",
        "@Action mutating func poke() throws { try #when(chime.heard < 2); pokes += 1 }",
        "@Action mutating func poke() throws { try #when(self.chime.heard < 2); pokes += 1 }",
        "@Action mutating func poke() throws { try #when(loud); pokes += 1 }\nvar loud: Bool { chime.heard > 1 }",
    ])
    func ownCodeCannotTouchPeers(own: String) {
        // The model's own code is on lines 27 and 28 of the door.
        let refusals = targetRefusals(in: Self.door(own))
        #expect(refusals.map(\.rule) == [.linkedRead], "\(refusals)")
        #expect(refusals.allSatisfy { [27, 28].contains($0.line) })
    }

    @Test("Claims and helpers cannot read through a linked door", arguments: [
        "@Invariant var leak: Bool { Self.look($chime.heard) > 0 }\nstatic func look(_ n: Int) -> Int { n }",
        "@Invariant var leak: Bool { $chime.heard > 0 }",
        "func leak() -> Int { _chime.heard }",
        "var leak: Int { self.$chime.heard }",
    ])
    func privateReads(_ source: String) {
        #expect(targetRefusals(in: Self.door(source)) == [GateRefusal(.linkedRead, line: 27)])
    }

    @Test("A member is @Owned or @Linked, not both")
    func bothMarks() {
        let source = """
            @_spi(Checking) import SwiftTLA
            @TLAModel
            struct Bell {
                @Outputs enum Output { case ring }

                private(set) var rings = 0
                @Action mutating func press() throws { outputs.ring() }
            }
            @TLAModel
            struct Door {
                @Owned @Linked var bell = Bell()
                @Action mutating func press() throws { try bell.press() }
            }
            """
        #expect { _ = try CompiledModel(source: source, declarationNamed: "Door") } throws: { error in
            String(describing: error).contains("A member is @Owned or @Linked, not both")
        }
    }

    @Test("The gate refuses a model held in an unmarked stored property at the author's line")
    func unmarkedModelProperty() throws {
        let chime = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct HeldChime {
                private(set) var heard = 0
                @Action mutating func hear() { heard += 1 }
            }
            """
        let holder = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Holder {
                private(set) var count = 0
                private(set) var chime: HeldChime = HeldChime()
                @Action mutating func poke() { count += 1 }
            }
            """
        let marked = holder.replacingOccurrences(of: "private(set) var chime:", with: "@Owned private(set) var chime:")
        let accepted = try runGateOnly(files: [("Chime.swift", chime), ("Holder.swift", marked)])
        try #require(accepted.status == 0, "\(accepted.output)")

        let result = try runGateOnly(files: [("Chime.swift", chime), ("Holder.swift", holder)])
        #expect(result.status != 0, "\(result.output)")
        let declaration = try #require(holder.split(separator: "\n", omittingEmptySubsequences: false)
            .firstIndex { $0.contains("var chime:") })
        #expect(result.output.split(separator: "\n").contains {
            $0.contains("Holder.swift:\(declaration + 1):") && $0.contains(": error: The type `HeldChime` is not in the subset.")
        }, "\(result.output)")
    }
}
