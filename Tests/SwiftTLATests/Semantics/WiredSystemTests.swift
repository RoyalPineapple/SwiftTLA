@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct WiredSystemTests {
    @Test("The wired pairing system reaches the same states as the one written by hand and keeps its claims")
    func pairingMatchesHandWrittenSystem() throws {
        let wired = try Pairing.Machine.ValidationScenario.run("pairing", checking: Set(Pairing.Machine.Property.allCases))
            .checkReport(maximumStates: 100_000)
        guard case .exhausted(let graph) = wired.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(wired)")
            return
        }
        #expect(wired.description.contains("pairedMeansBound"))
        let byHand = try PairingByHand.Machine.ValidationScenario.run("pairing",
            checking: Set(PairingByHand.Machine.Property.allCases)).checkReport(maximumStates: 100_000)
        guard case .exhausted(let handGraph) = byHand.outcome else {
            Issue.record("the hand-written system did not finish:\n\(byHand)")
            return
        }
        let edges = graph.transitions.values.reduce(0) { $0 + $1.count }
        let handEdges = handGraph.transitions.values.reduce(0) { $0 + $1.count }
        #expect(graph.transitions.count == 14)
        #expect(edges == 26)
        #expect(graph.transitions.count == handGraph.transitions.count)
        #expect(edges == handEdges)

        func projected(_ fields: [String: TLAValue], _ names: [String]) -> String {
            names.map { fields[$0].map { "\($0)" } ?? "?" }.joined(separator: "/")
        }
        let states = try Set(graph.transitions.keys.map { snapshot in
            let projection = try graph.formalProjection(of: snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            return projected(fields, ["phoneState", "deviceState", "serverBlocked"])
        })
        let handStates = try Set(handGraph.transitions.keys.map { snapshot in
            let projection = try handGraph.formalProjection(of: snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            return projected(fields, ["phone", "device", "blocked"])
        })
        #expect(states == handStates)
    }

    @Test("A wire carries the effect's value to the receiving action, in the order it was sent")
    func payloadWire() throws {
        let initial = try MeteredLog.Interleaving.makeMachine()
        var path = initial
        try #require(try !path.isEnabled(.deliver_meter_reading))
        try path.send(.meter_tick)
        try path.send(.meter_tick)
        try path.send(.deliver_meter_reading)
        try path.send(.deliver_meter_reading)
        #expect(try !path.isEnabled(.deliver_meter_reading))

        let report = try initial.checkReport(properties: [.bothRecorded], checkDeadlock: false, maximumStates: 1_000)
        guard case .reached? = report.goals[.bothRecorded] else {
            Issue.record("the log never stored both readings in order:\n\(report)")
            return
        }
    }

    @Test("A wire with unaccepted: .discard drops a message its receiver refuses")
    func discardingWire() throws {
        var path = try BellAndLamp.Interleaving.makeMachine()
        try path.send(.bell_press)
        #expect(try !path.isEnabled(.discard_bell_ring))
        try path.send(.deliver_bell_ring)
        try path.send(.bell_press)
        #expect(try !path.isEnabled(.deliver_bell_ring))
        #expect(try path.isEnabled(.discard_bell_ring))
        #expect(try !path.isEnabled(.lamp_light))
        try path.send(.discard_bell_ring)
        #expect(try !path.isEnabled(.discard_bell_ring))
    }

    @Test("A member's invariant is checked in the system and reported under the member's role")
    func memberInvariantIsQualified() throws {
        #expect(TickCounting.Interleaving.propertyDisplayNames[.counter_belowTwo] == "counter.belowTwo")
        let report = try TickCounting.Interleaving.makeMachine()
            .checkReport(properties: [.counter_belowTwo], checkDeadlock: false, maximumStates: 1_000)
        guard case .counterexample = report.outcome else {
            Issue.record("the counter reached two without a finding:\n\(report)")
            return
        }
        #expect(report.description.contains("counter.belowTwo"))
    }

    // MARK: - Diagnostics

    private func diagnostic(_ source: String) -> String? {
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Linked")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    private func expectDiagnostic(_ source: String, _ expected: String,
                                  sourceLocation: SourceLocation = #_sourceLocation) {
        guard let message = diagnostic(source) else {
            Issue.record("the system compiled, expected: \(expected)", sourceLocation: sourceLocation)
            return
        }
        #expect(message.contains(expected), "\(message)", sourceLocation: sourceLocation)
    }

    @Test("The default system source compiles")
    func defaultSourceCompiles() {
        #expect(diagnostic(WiredSystemSourceFixture.source()) == nil)
    }

    @Test("Rule 1: a wire names an action of the receiver")
    func wireToUnknownAction() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .sleep)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """), "'sleep' is not an action of 'Device'")
    }

    @Test("Rule 1: a wire's payload matches the receiving action's parameters")
    func wireWithMismatchedPayload() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, WiredSystemSourceFixture.logger],
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var logger = Logger()",
            wires: """
            Wire(\\.phone, .pairRequest, to: \\.logger, Logger.Action.Delivery.record)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """), "This wire cannot be delivered")
    }

    @Test("Rule 2: an effect has at most one wire")
    func effectWiredTwice() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """), "An effect has at most one wire")
    }

    @Test("Rule 8: a system has no state of its own")
    func systemWithOwnState() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0"), "is not a member model")
    }

    @Test("Rule 8: a system has no actions of its own")
    func systemWithOwnAction() {
        expectDiagnostic(WiredSystemSourceFixture.source(extra: "@Action mutating func reset() {}"),
                         "no actions or methods of its own")
    }

    @Test("Members in a dictionary are not supported yet")
    func dictionaryMembers() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var phones: [Int: Phone] = [:]"),
            "Members stored in a collection")
    }

    @Test("A system as a member of a system is not supported yet")
    func nestedSystem() {
        let inner = """
            @TLAModel
            struct Inner {
                \(WiredSystemSourceFixture.phone)
                \(WiredSystemSourceFixture.device)
                \(WiredSystemSourceFixture.stored)
                @Wiring var wires: Wires<Self> {
                    \(WiredSystemSourceFixture.wires)
                }
            }
            """
        expectDiagnostic(WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, inner],
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var inner = Inner()"),
            "A system as a member of a system is not supported yet")
    }

    @Test("Lossy wires are not supported yet")
    func lossyWire() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested, lossy: true)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """), "Lossy wires are not supported yet")
    }

    @Test("A member with a process is not supported yet")
    func memberWithProcess() {
        let worker = """
            @TLAModel
            struct Worker {
                fileprivate(set) var done = false
                @Action mutating func finish() { done = true }
                @Process("worker") static func run() async throws {
                    await finish()
                }
            }
            """
        expectDiagnostic(WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, worker],
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var worker = Worker()"),
            "A member with a @Process is not supported in a system yet")
    }

    @Test("A member model is declared inside the system")
    func memberDeclaredOutside() {
        let source = WiredSystemSourceFixture.source(models: [WiredSystemSourceFixture.phone])
            + "\n" + WiredSystemSourceFixture.device
        expectDiagnostic(source, "Declare the model 'Device' inside 'Linked'")
    }
}
