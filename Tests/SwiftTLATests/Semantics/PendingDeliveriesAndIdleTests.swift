@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// A model with wires reads, in its own claims, the messages waiting on its own wires (`pendingDeliveries`), each a case
/// of its generated `Delivery` named after the wire's effect or its `as:` name. Every model is idle (`isIdle`) when no
/// message waits on a wire at any depth inside it and none of its inside steps can run: its claims read it from the
/// struct, and code outside reads it from the machine. A wire's queue holds one message unless it says `capacity:`.
struct PendingDeliveriesAndIdleTests {
    @Test("A claim reads the messages waiting on the model's own wires, wire by wire, oldest first, with their values")
    func claimsReadPendingDeliveries() throws {
        let start = try QuietRoom.Interleaving.makeMachine()
        let report = try start.checkReport(properties: [.everyWireWaits, .idleExactlyWhenNothingWaits],
            checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted = report.outcome, case .reached? = report.goals[.everyWireWaits] else {
            Issue.record("the waiting messages were not read as written:\n\(report)")
            return
        }
        let failing = try start.checkReport(properties: [.neverFourWaiting], checkDeadlock: false, maximumStates: 10_000)
        guard case .counterexample = failing.outcome else {
            Issue.record("four waiting messages were never found:\n\(failing)")
            return
        }
    }

    @Test("A wire holds one message unless it says capacity:, in a check and in a running model alike")
    func capacityBoundsEachWire() throws {
        var room = try QuietRoom.Interleaving.makeMachine()
        try room.send(.mute)
        try room.send(.muteRight)
        try room.send(.turn)
        try room.send(.turn)
        #expect(room.snapshot.queues.map(\.count) == [1, 1, 2])

        var bell = try StuckBell.Interleaving.makeMachine()
        try bell.send(.press)
        // The ring waits, and the wire holds one: a second press would overfill it, so it is no step.
        #expect(try !bell.isEnabled(.press))
        let full = bell
        #expect(throws: (any Error).self) {
            var again = full
            try again.send(.press)
        }
        var run = try StuckBell.Interleaving.makeMachine()
        #expect(try run.run(.press).isEmpty)
        #expect(try run.isEnabled(.press))
    }

    @Test("A model is idle when nothing waits and nothing can run; quiet with a refused message, it is not idle")
    func idleness() throws {
        var room = try QuietRoom.Interleaving.makeMachine()
        #expect(try room.isIdle)
        #expect(try room._systemModel().isIdle)
        try room.send(.turn)
        #expect(try !room.isIdle)
        #expect(try !room._systemModel().isIdle)
        #expect(try room.run(.mute).isEmpty)
        #expect(try room.isIdle)

        var bell = try StuckBell.Interleaving.makeMachine()
        #expect(try bell.run(.press).isEmpty)
        #expect(try bell.isIdle)
        // The lit lamp refuses the second ring: nothing can run, so the running model stops, and a message waits.
        #expect(try bell.run(.press).isEmpty)
        #expect(bell.snapshot.queues.map(\.count) == [1])
        #expect(try !bell.isIdle)
        let report = try StuckBell.Interleaving.makeMachine().checkReport(properties: [.waitsWhileLit],
            checkDeadlock: false, maximumStates: 1_000)
        guard case .reached? = report.goals[.waitsWhileLit] else {
            Issue.record("the claim never saw the refused ring waiting:\n\(report)")
            return
        }
    }

    @Test("A message waiting inside a member keeps the model holding it from being idle")
    func idlenessAtEveryDepth() throws {
        var box = try TickBox.Interleaving.makeMachine()
        #expect(try box.isIdle)
        try box.send(.advance)
        // The tick waits on the inner wire: the box has no wire of its own, but it is not idle.
        #expect(box.snapshot.queues.isEmpty)
        #expect(try !box.isIdle)
        #expect(try !box._systemModel().counting.isIdle)
        try box.send(._inside_counting(.deliver_ticker_tick))
        #expect(try box.isIdle)
        #expect(try box._systemModel().counting.isIdle)
    }

    @Test("A model without members is idle when no turn of its process can run; one of @Action steps always is")
    func idlenessOfASingleModel() throws {
        var worker = try Worker.Machine.makeMachine()
        #expect(try worker.isIdle)
        try worker.send(.assign)
        #expect(try !worker.isIdle)
        #expect(try Bell.Machine.makeMachine().isIdle)
    }

    @Test("pendingDeliveries is the model's: code outside it cannot read it")
    func pendingDeliveriesIsPrivate() throws {
        let system = """
            import SwiftTLA
            import SwiftTLAMacros

            @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
            @Effects enum DeviceOut: Hashable, Sendable { case accepted }

            \(WiredSystemSourceFixture.phone)

            \(WiredSystemSourceFixture.device)

            @TLAModel
            struct Linked {
                \(WiredSystemSourceFixture.stored)

                @Wiring var wires: Wires<Self> {
                    \(WiredSystemSourceFixture.wires)
                }

                @Invariant var atMostOneWaiting: Bool { pendingDeliveries.count <= 1 }
            }
            """
        let reads = """
            @main struct Client {
                static func main() throws {
                    let linked = try Linked.Interleaving.makeMachine()._systemModel()
                    print(linked.isIdle)
                }
            }
            """
        let readable = try runExternalGeneratedConsumer(files: [("System.swift", system), ("Client.swift", reads)],
            run: false)
        #expect(readable.status == 0, "\(readable.output)")
        let hidden = try runExternalGeneratedConsumer(files: [("System.swift", system), ("Client.swift", """
            @main struct Client {
                static func main() throws {
                    let linked = try Linked.Interleaving.makeMachine()._systemModel()
                    print(linked.pendingDeliveries)
                }
            }
            """)], run: false)
        #expect(hidden.status != 0, "\(hidden.output)")
        #expect(hidden.output.contains("pendingDeliveries"), "\(hidden.output)")
    }

    // MARK: - Diagnostics

    private func expectDiagnostic(_ source: String, _ expected: String, sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Linked")
            Issue.record("the model compiled, expected: \(expected)", sourceLocation: sourceLocation)
        } catch {
            #expect(String(describing: error).contains(expected), "\(error)", sourceLocation: sourceLocation)
        }
    }

    @Test("A wire's capacity is a whole number of 1 or more")
    func capacityIsAPositiveLiteral() {
        for capacity in ["0", "-1", "two"] {
            expectDiagnostic(WiredSystemSourceFixture.source(wires: """
                Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested, capacity: \(capacity))
                Wire(\\.device, .accepted, to: \\.phone, .paired)
                Passthrough(\\.phone, .tapPair)
                """), "Write the capacity as a whole number of 1 or more")
        }
    }

    @Test("A capacity read from the Configuration is reported as not supported yet")
    func capacityFromConfiguration() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested, capacity: \\Self.limit)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            Passthrough(\\.phone, .tapPair)
            """), "A capacity read from the model's Configuration is not supported yet")
    }

    @Test("Two wires whose messages share a name are told apart with as:, a Swift identifier used once")
    func deliveryNames() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired, as: "pairRequest")
            Passthrough(\\.phone, .tapPair)
            """), "carry a message named 'pairRequest'")
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested, as: "pair request")
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            Passthrough(\\.phone, .tapPair)
            """), "is not a valid Swift identifier")
        // Renamed, the two wires compile as far as a system does.
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired, unaccepted: .discard, capacity: 2, as: "linked")
            Passthrough(\\.phone, .tapPair)
            """), "is not supported yet")
    }

    @Test("An own action does not read pendingDeliveries or isIdle: they are for the claims")
    func actionReadsObservation() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0",
            extra: "@Action mutating func reset() throws { try require(isIdle); count = 0 }"),
            "The action 'reset' reads pendingDeliveries or isIdle")
    }
}
