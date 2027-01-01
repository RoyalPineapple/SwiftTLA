@testable import CheckFixtures
import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// A model with linked members reads, in its own claims, the messages waiting on its own wires (`pendingDeliveries`):
/// each a case of its generated `Delivery`, an output of a linked member (`chimeOutput`) or a message sent through its
/// door (`sentTo_chime`). Every model is idle (`isIdle`) when no message waits on a wire at any depth inside it and
/// none of its inside steps can run: its claims read it from the struct, and code outside reads it from the machine.
/// A linked member's inbox and outbox each hold one message unless its mark says `@Linked(capacity:)`.
struct PendingDeliveriesAndIdleTests {
    @Test("Temporal getters select the system only for a wire observation")
    func selectedTemporalDeliveries() throws {
        typealias Machine = _CheckedSubject<DeliveryObserver>
        let claims = DeliveryObserver._SwiftTLASystem.claims
        let flags: [Machine.Property: _SystemObservation] = Dictionary(uniqueKeysWithValues: claims.map { ($0.property, $0.observesSystem) })
        #expect(flags[.posted] == .fields)
        #expect(flags[.drained] == .idle)
        #expect(flags[.delivered] == .pending)

        var panel = try Machine(configuredWith: .init())
        let posted = try panel.temporalProperties(checking: [.posted])
        let drained = try panel.temporalProperties(checking: [.drained])
        #expect(Set(posted.keys) == [.posted])
        #expect(Set(drained.keys) == [.drained])
        let sent = try #require(posted[.posted]?.predicates.first)
        let idle = try #require(drained[.drained]?.predicates.first)
        let delivered = try panel.temporalProperties(checking: [.delivered])
        #expect(Set(delivered.keys) == [.delivered])
        guard case .leadsTo(let waiting, let heard)? = delivered[.delivered] else {
            Issue.record("Expected waitingForRing ~> heard")
            return
        }

        // Select once on the empty start, then call the same getters on each later snapshot.
        let empty = panel.snapshot
        try panel.step(.press)
        let inbox = panel.snapshot
        try panel.step(.deliver_self__send_bell)
        let outbox = panel.snapshot
        try panel.step(.deliver_bell_outputs)
        let clear = panel.snapshot
        let row = [empty, inbox, outbox, clear]
        #expect(row.map { $0.queues.map(\.pending.count) } == [[0, 0], [0, 1], [1, 0], [0, 0]])
        #expect(try row.map { try sent($0, $0) } == [false, true, true, true])
        #expect(try row.map { try idle($0, $0) } == [true, false, false, true])
        #expect(try row.map { try waiting($0, $0) } == [false, true, true, false])
        #expect(try row.map { try heard($0, $0) } == [false, false, false, true])
        #expect(panel.snapshot == clear)
    }

    @Test("The same delivery getters export against the physical wires")
    func exportedTemporalDeliveries() throws {
        let path = testSourceFile("../CheckFixtures/WiredSystemMemberFixtures.swift")
        let gate = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(gate.diagnostics.isEmpty, "\(gate.diagnostics)")
        let model = try #require(gate.models.first { $0.name.swift == "DeliveryObserver" })
        let exported = try model.exported()
        #expect(exported.tla.contains("Len(bell_inbox)"))
        #expect(exported.tla.contains("Len(bell_outbox)"))
        #expect(exported.configuration.contains("PROPERTY posted"))
        #expect(exported.configuration.contains("PROPERTY drained"))
        #expect(exported.configuration.contains("PROPERTY delivered"))
        #expect(exported.tla.contains("~>"))
    }

    @Test("A claim reads the messages waiting on the model's own wires, wire by wire, oldest first, with their values")
    func claimsReadPendingDeliveries() throws {
        let start = try _CheckedSubject<QuietRoom>(configuredWith: .init())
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

    @Test("The second mute waits at a muted speaker independently of the four-message limit")
    func refusedMuteAtTheSpeaker() throws {
        let start = try _CheckedSubject<QuietRoom>(configuredWith: .init())
        // The idle check already sees this delivery fail. The receiver check
        // must reuse that refusal while preserving the original three moves.
        let report = try start.checkReport(properties: [.idleExactlyWhenNothingWaits, .NoUnacceptedMessage],
                                           checkDeadlock: false, maximumStates: 10_000)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("the muted speaker accepted a second mute:\n\(report)")
            return
        }
        #expect(witness.violations == [.invariant(.NoUnacceptedMessage)])
        let trace = witness.transitions.compactMap(\.action)
        #expect(trace == [.mute, .deliver_self__send_left, .mute])
        #expect(witness.transitions.count == 3)
        var room = start
        for transition in witness.transitions {
            #expect(room.snapshot == transition.before)
            try room.step(try #require(transition.action))
            #expect(room.snapshot == transition.after)
        }
        #expect(room.snapshot.queues.map(\.pending.count) == [1, 0, 0, 1, 0, 0])
        #expect(try room._systemModel().$left.member.isMuted)
        #expect(try !room.isEnabled(.deliver_self__send_left))
        #expect(try room.violatedInvariants(checking: [.neverFourWaiting], atLevel: 3).isEmpty)
        // The output no longer takes any space. The second mute is still refused.
        try room.step(.deliver_left_outputs)
        #expect(room.snapshot.queues.map(\.pending.count) == [0, 0, 0, 1, 0, 0])
        #expect(try !room.isEnabled(.deliver_self__send_left))
        #expect(try room.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 4) == [.NoUnacceptedMessage])
    }

    @Test("A linked member's queue holds one message unless it says capacity:, in a check and in a running model alike")
    func capacityBoundsEachWire() throws {
        var room = try _CheckedSubject<QuietRoom>(configuredWith: .init())
        try room.step(.mute)
        try room.step(.deliver_self__send_left)
        try room.step(.muteRight)
        try room.step(.deliver_self__send_right)
        try room.step(.turn)
        try room.step(.deliver_self__send_knob)
        try room.step(.turn)
        try room.step(.deliver_self__send_knob)
        #expect(room.snapshot.queues.map(\.pending.count) == [1, 1, 2, 0, 0, 0])

        var bell = try _CheckedSubject<StuckBell>(configuredWith: .init())
        try bell.step(.press)
        // The ring waits at the lamp's door, which holds one: a second press would overfill it, so it is no step.
        #expect(try !bell.isEnabled(.press))
        let full = bell
        var again = full
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) {
            try again.step(.press)
        }
        #expect(again.snapshot == full.snapshot)
        var run = try _CheckedSubject<StuckBell>(configuredWith: .init())
        #expect(try run.send(.press).isEmpty)
        #expect(try run.isEnabled(.press))
    }

    @Test("A model is idle when nothing waits and nothing can run; quiet with a refused message, it is not idle")
    func idleness() throws {
        var room = try _CheckedSubject<QuietRoom>(configuredWith: .init())
        #expect(try room.isIdle)
        #expect(try room._systemModel().isIdle)
        try room.step(.turn)
        #expect(try !room.isIdle)
        #expect(try !room._systemModel().isIdle)
        #expect(try room.send(.mute).isEmpty)
        #expect(try room.isIdle)

        var bell = try _CheckedSubject<StuckBell>(configuredWith: .init())
        #expect(try bell.send(.press).isEmpty)
        #expect(try bell.isIdle)
        // The lit lamp refuses the second ring: nothing can run, so the running model stops, and a message waits.
        #expect(try bell.send(.press).isEmpty)
        #expect(bell.snapshot.queues.map(\.pending.count) == [1])
        #expect(try !bell.isIdle)
        let report = try _CheckedSubject<StuckBell>(configuredWith: .init()).checkReport(properties: [.waitsWhileLit],
            checkDeadlock: false, maximumStates: 1_000)
        guard case .reached? = report.goals[.waitsWhileLit] else {
            Issue.record("the claim never saw the refused ring waiting:\n\(report)")
            return
        }
        // The refused ring is a finding: the built-in check fails at the second press.
        let refused = try _CheckedSubject<StuckBell>(configuredWith: .init()).checkReport(properties: [.NoUnacceptedMessage],
            checkDeadlock: false, maximumStates: 1_000)
        guard case .counterexample(let witness) = refused.outcome else {
            Issue.record("the refused ring passed the check:\n\(refused)")
            return
        }
        #expect(witness.transitions.compactMap(\.action) == [.press, .deliver_self__send_lamp, .press])
        #expect(witness.violations == [.invariant(.NoUnacceptedMessage)])
        #expect(witness.transitions.count == 3)
        #expect(witness.transitions.last?.after == bell.snapshot)
        #expect(try bell._systemModel().$lamp.member.lit)
        #expect(try !bell.isEnabled(.deliver_self__send_lamp))
        #expect(try bell.matchedReachabilityProperties(checking: [.waitsWhileLit]) == [.waitsWhileLit])
    }

    @Test("A message waiting inside a member keeps the model holding it from being idle")
    func idlenessAtEveryDepth() throws {
        var box = try _CheckedSubject<TickBox>(configuredWith: .init())
        #expect(try box.isIdle)
        try box.step(.advance)
        // The tick waits at the inner door: the box has no wire of its own, but it is not idle.
        #expect(box.snapshot.queues.isEmpty)
        #expect(try !box.isIdle)
        #expect(try !box._systemModel().counting.isIdle)
        try box.step(._inside_counting(.deliver_self__send_counter))
        #expect(try box.isIdle)
        #expect(try box._systemModel().counting.isIdle)
    }

    @Test("A model without members is idle when no turn of its process can run; one of @Action steps always is")
    func idlenessOfASingleModel() throws {
        var worker = try Worker(configuredWith: .init())
        #expect(try worker.isIdle)
        try worker.step(.assign)
        #expect(try !worker.isIdle)
        #expect(try Bell(configuredWith: .init()).isIdle)
    }

    @Test("pendingDeliveries is the model's: code outside it cannot read it")
    func pendingDeliveriesIsPrivate() throws {
        let system = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            \(WiredSystemSourceFixture.phone)

            \(WiredSystemSourceFixture.device)

            @TLAModel
            struct Linked {
                \(WiredSystemSourceFixture.linkedStored())

                \(WiredSystemSourceFixture.linkedBody)

                @Invariant var atMostOneWaiting: Bool { pendingDeliveries.count <= 1 }
            }
            """
        func client(_ property: String) -> String {
            """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let linked = try _CheckedSubject<Linked>(configuredWith: .init())._systemModel()
                    print(linked.\(property))
                }
            }
            """
        }
        let readable = try runExternalGeneratedConsumer(
            files: [("System.swift", system), ("Client.swift", client("isIdle"))], run: false)
        try #require(readable.status == 0, "\(readable.output)")
        let hidden = try runExternalGeneratedConsumer(
            files: [("System.swift", system), ("Client.swift", client("pendingDeliveries"))], run: false)
        #expect(hidden.status != 0, "\(hidden.output)")
        #expect(hidden.output.split(whereSeparator: \.isNewline).contains {
            $0.contains("Client.swift:") && $0.contains("error: 'pendingDeliveries' is inaccessible due to 'private' protection level")
        }, "\(hidden.output)")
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

    @Test("A linked member's queue holds a whole number of 1 or more")
    func capacityIsAPositiveLiteral() {
        for capacity in ["0", "-1", "two"] {
            expectDiagnostic(WiredSystemSourceFixture.source(stored: WiredSystemSourceFixture.linkedStored(capacity: capacity),
                body: WiredSystemSourceFixture.linkedBody), "Write `@Linked(capacity: n)` with a positive number.")
        }
    }

    @Test("A capacity read from the Configuration is reported as not supported yet")
    func capacityFromConfiguration() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: WiredSystemSourceFixture.linkedStored(capacity: "\\Self.limit"),
            body: WiredSystemSourceFixture.linkedBody),
            "A capacity read from the model's Configuration is not supported yet")
    }

    @Test("An own action does not read pendingDeliveries or isIdle: they are for the claims")
    func actionReadsObservation() {
        let source = WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0",
            extra: "@Action mutating func reset() throws { try #when(isIdle); count = 0 }")
        let line = source.split(separator: "\n", omittingEmptySubsequences: false).firstIndex { $0.contains("func reset()") }
        let refusals = targetRefusals(in: source)
        #expect(refusals.contains(GateRefusal(.wireObservation, line: (line ?? -1) + 1)), "\(refusals)")
    }
}
