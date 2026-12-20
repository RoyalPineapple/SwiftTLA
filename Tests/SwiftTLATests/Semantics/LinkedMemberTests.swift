@testable import SwiftTLA
import SwiftTLACompiler
import Testing

/// `@Linked` members: what is sent through a linked member's door, and what it answers, is in flight. The run of an
/// input does not deliver it; a `MachineActor` delivers it afterwards, and lets other inputs in between. The check
/// takes every input at every state.
struct LinkedMemberTests {
    @Test("The steps in flight are the deliveries on a linked member's wires and its own steps, at any depth")
    func inFlightSteps() {
        // The doorbell's wires: the chime's outputs (1) and its door (2). The bell is owned: it has no wire.
        #expect(LinkedDoorbell.Machine._liveInFlightInsideSteps == [1, 2])
        #expect(OwnedDoorbell.Machine._systemInsideStepCount == 0)
        // The house has no wire of its own: its inside steps are its owned member's, numbered from 1.
        #expect(LinkedDoorbellHouse.Machine._liveInFlightInsideSteps == [1, 2])
    }

    @Test("The run of an input leaves a message to a linked member at its door; an owned one hears it in the step")
    func runHoldsInFlight() throws {
        var peer = try LinkedDoorbell.Machine.makeMachine()
        var committed = 0
        try MachineRun.run(&peer, input: .press, committed: &committed,
                           holding: LinkedDoorbell.Machine._liveInFlightInsideSteps) { _, _ in }
        // One step: the press, with the bell's output taken by the doorbell inside it. The ring waits at the door.
        #expect(committed == 1)
        #expect(peer.snapshot.queues.map(\.count) == [0, 1])
        #expect(look(try peer._liveState.$chime.heard) == 0)

        var child = try OwnedDoorbell.Machine.makeMachine()
        let outputs = try child.send(.press)
        #expect(outputs == [.chimed(count: 1)])
        #expect(try child._liveState.chime.heard == 1)
        // Two walls in, the press reaches the doorbell's bell, and its ring waits at the door inside the doorbell.
        var house = try LinkedDoorbellHouse.Machine.makeMachine()
        #expect(try house.send(.press) == [.chimed(count: 1)])
    }

    @Test("A value's send takes the steps in flight too: it has no one else to take them")
    func valueSendDrains() throws {
        var machine = try LinkedDoorbell.Machine.makeMachine()
        #expect(try machine.send(.press) == [.chimed(count: 1)])
        #expect(look(try machine._liveState.$chime.heard) == 1)
    }

    @Test("The check takes a second press while the first ring is still in flight")
    func checkInterleaves() throws {
        let report = try LinkedDoorbell.Machine.ValidationScenario.run("peer",
            checking: Set(LinkedDoorbell.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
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

    @Test("An actor delivers what is in flight after the run, hands the peer's outputs to the handler, and settles")
    func actorDelivers() async throws {
        let heard = Locked<[Int]>([])
        let actor = try await LinkedDoorbell.Machine.Actor { output, _, _ in
            if case .chimed(let count) = output { heard.withLock { $0.append(count) } }
        }
        try await actor.send(.press)
        try await actor.send(.press)
        try await actor.settle()
        #expect(heard.withLock { $0 } == [1, 2])
        #expect(look(try await actor.model.$chime.heard) == 2)
        #expect(try await actor.model.bell.rings == 2)
    }

    private static func door(_ own: String) -> String {
        """
        import SwiftTLA
        @TLAModel(effects: BellOut.self)
        struct Bell {
            private(set) var rings = 0
            @Action mutating func press() throws { effects.ring() }
        }
        @Effects enum BellOut { case ring }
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
            private mutating func bellSaid(_ output: BellOut) throws {
                switch output {
                case .ring: try $chime.send(.hear)
                }
            }
            @Invariant var heardNoMoreThanRung: Bool { look($chime.heard) <= bell.rings + 10 }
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

    @Test("The model's own code reaches a child directly; a claim reads a peer", arguments: [
        "@Action mutating func poke() throws { pokes += 1; try bell.press() }",
        "@Action mutating func poke() throws { try #when(bell.rings < 2); pokes += 1 }",
    ])
    func ownCodeOwnsChildren(own: String) {
        // A system compiles only through its generated machine, so the reader stops later, at that rule: not at a peer.
        let message = diagnostic(own)
        #expect(message?.contains("is a @Linked") != true, "\(message ?? "compiled")")
        #expect(message?.contains("checked through its generated machine") == true, "\(message ?? "compiled")")
    }

    @Test("The model's own code cannot call or read a peer: it goes through the front door", arguments: [
        "@Action mutating func poke() throws { pokes += 1; try chime.hear() }",
        "@Action mutating func poke() throws { try #when(chime.heard < 2); pokes += 1 }",
        "@Action mutating func poke() throws { try #when(self.chime.heard < 2); pokes += 1 }",
        "@Action mutating func poke() throws { try #when(loud); pokes += 1 }\nvar loud: Bool { chime.heard > 1 }",
    ])
    func ownCodeCannotTouchPeers(own: String) {
        let message = diagnostic(own)
        #expect(message?.contains("'chime' is @Linked") == true, "\(message ?? "compiled")")
    }

    @Test("A member is @Owned or @Linked, not both")
    func bothMarks() {
        let source = """
            import SwiftTLA
            @TLAModel(effects: Out.self)
            struct Bell {
                private(set) var rings = 0
                @Action mutating func press() throws { effects.ring() }
            }
            @Effects enum Out { case ring }
            @TLAModel
            struct Door {
                @Owned @Linked var bell = Bell()
                @Action mutating func press() throws { try bell.press() }
            }
            """
        #expect(throws: (any Error).self) { _ = try CompiledModel(source: source, declarationNamed: "Door") }
    }

    @Test("Checked by Swift: a model held in an unmarked stored property is refused at the author's line")
    func unmarkedModelProperty() throws {
        let chime = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct HeldChime {
                private(set) var heard = 0
                @Action mutating func hear() { heard += 1 }
            }
            """
        let holder = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Holder {
                private(set) var count = 0
                private(set) var chime: HeldChime = HeldChime()
                @Action mutating func poke() { count += 1 }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Chime.swift", chime), ("Holder.swift", holder),
            ("main.swift", "")], run: false)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("Holder.swift:7:")
            && result.output.contains("If HeldChime is a model, a property that holds it is a member: mark it @Owned or @Linked"),
            "\(result.output)")
    }
}
