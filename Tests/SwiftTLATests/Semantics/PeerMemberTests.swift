@testable import SwiftTLA
import SwiftTLACompiler
import Testing

/// `@Peer` members: a wire touching a peer is in flight. The run of an input does not deliver it; a `MachineActor`
/// delivers it afterwards, and lets other inputs in between. The check takes every input at every state.
struct PeerMemberTests {
    @Test("The steps in flight are the deliveries on wires touching a peer and the peer's own steps, at any depth")
    func inFlightSteps() {
        #expect(PeerDoorbell.Machine._liveInFlightInsideSteps == [1])
        #expect(ChildDoorbell.Machine._liveInFlightInsideSteps.isEmpty)
        // The house has no wire of its own: its inside steps are its child's, numbered from 1.
        #expect(PeerDoorbellHouse.Machine._liveInFlightInsideSteps == [1])
    }

    @Test("The run of an input leaves a message to a peer on its wire; a child hears it in the same run")
    func runHoldsInFlight() throws {
        var peer = try PeerDoorbell.Machine.makeMachine()
        var committed = 0
        try MachineRun.run(&peer, input: .press, committed: &committed,
                           holding: PeerDoorbell.Machine._liveInFlightInsideSteps) { _, _ in }
        #expect(committed == 1)
        #expect(peer.snapshot.queues == [[TransitionEffectObservation](repeating: peer.snapshot.queues[0][0], count: 1)])
        #expect(try peer._liveState.chime.heard == 0)

        var child = try ChildDoorbell.Machine.makeMachine()
        let outputs = try child.send(.press)
        #expect(outputs == [.chimed(1)])
        #expect(try child._liveState.chime.heard == 1)
    }

    @Test("A value's send takes the steps in flight too: it has no one else to take them")
    func valueSendDrains() throws {
        var machine = try PeerDoorbell.Machine.makeMachine()
        #expect(try machine.send(.press) == [.chimed(1)])
        #expect(try machine._liveState.chime.heard == 1)
    }

    @Test("The check takes a second press while the first ring is still in flight")
    func checkInterleaves() throws {
        let report = try PeerDoorbell.Machine.ValidationScenario.run("peer",
            checking: Set(PeerDoorbell.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // rings, heard, queued: (0,0,0) (1,0,1) (1,1,0) (2,0,2) (2,1,1) (2,2,0): the press at (1,0,1) is in flight.
        #expect(graph.transitions.count == 6, "\(report)")
    }

    @Test("An actor delivers what is in flight after the run, hands the peer's outputs to the handler, and settles")
    func actorDelivers() async throws {
        let heard = Locked<[Int]>([])
        let actor = try await PeerDoorbell.Machine.Actor { output, _, _ in
            if case .chimed(let count) = output { heard.withLock { $0.append(count) } }
        }
        try await actor.send(.press)
        try await actor.send(.press)
        try await actor.settle()
        #expect(heard.withLock { $0 } == [1, 2])
        #expect(try await actor.model.chime.heard == 2)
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
            @Child private(set) var bell = Bell()
            @Peer private(set) var chime = Chime()
            private(set) var pokes = 0
            @Wiring var wires: Wires<Self> {
                Wire(\\.bell, .ring, to: \\.chime, .hear)
                Passthrough(\\.bell, .press)
            }
            @Invariant var heardNoMoreThanRung: Bool { chime.heard <= bell.rings + 10 }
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
        #expect(message?.contains("is a @Peer") != true, "\(message ?? "compiled")")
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
        #expect(message?.contains("'chime' is a @Peer") == true, "\(message ?? "compiled")")
    }

    @Test("A member is a @Child or a @Peer, not both")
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
                @Child @Peer private(set) var bell = Bell()
                @Wiring var wires: Wires<Self> {
                    Ignored(\\.bell, .ring)
                    Passthrough(\\.bell, .press)
                }
            }
            """
        #expect(throws: (any Error).self) { _ = try CompiledModel(source: source, declarationNamed: "Door") }
    }
}
