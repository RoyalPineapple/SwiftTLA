@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct WiredSystemTests {
    @Test("The wired pairing system, with its members at file scope, reaches the states of the one written by hand")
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
        try path.send(.meter(.tick))
        try path.send(.meter(.tick))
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
        try path.send(.bell(.press))
        #expect(try !path.isEnabled(.discard_bell_ring))
        try path.send(.deliver_bell_ring)
        try path.send(.bell(.press))
        #expect(try !path.isEnabled(.deliver_bell_ring))
        #expect(try path.isEnabled(.discard_bell_ring))
        #expect(try !path.isEnabled(.lamp(.light)))
        try path.send(.discard_bell_ring)
        #expect(try !path.isEnabled(.discard_bell_ring))
    }

    @Test("A member's invariant is checked in the system and reported under the member's role")
    func memberInvariantIsQualified() throws {
        #expect(TickCounting.Interleaving.propertyDisplayNames[.counter(.belowTwo)] == "counter.belowTwo")
        let report = try TickCounting.Interleaving.makeMachine()
            .checkReport(properties: [.counter(.belowTwo)], checkDeadlock: false, maximumStates: 1_000)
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

    /// Compiles the system and a client in their own module. Swift checks the wires against the members' types.
    private func typeCheck(_ source: String) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [("System.swift", source),
            ("Client.swift", "@main struct Client { static func main() {} }")], run: false)
    }

    @Test("A system reads, and compiling it to one formal model is reported as not supported yet")
    func defaultSourceReads() {
        expectDiagnostic(WiredSystemSourceFixture.source(), "is not supported yet")
    }

    @Test("A member model may be declared outside the system")
    func memberDeclaredOutside() {
        expectDiagnostic(WiredSystemSourceFixture.source(models: [WiredSystemSourceFixture.phone],
            outside: [WiredSystemSourceFixture.device]), "is not supported yet")
    }

    @Test("A system whose members are declared in another file runs in a client")
    func membersInAnotherFile() throws {
        let members = """
            import SwiftTLA
            import SwiftTLAMacros

            @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
            @Effects enum DeviceOut: Hashable, Sendable { case accepted }

            \(WiredSystemSourceFixture.phone)

            \(WiredSystemSourceFixture.device)
            """
        let system = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Linked {
                \(WiredSystemSourceFixture.stored)

                @Wiring var wires: Wires<Self> {
                    \(WiredSystemSourceFixture.wires)
                }
            }
            """
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let report = try Linked.Machine.ValidationScenario.run("linked",
                        checking: Set(Linked.Machine.Property.allCases)).checkReport(maximumStates: 1_000)
                    print("\\(report)")
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Members.swift", members), ("System.swift", system),
            ("Client.swift", client)])
        #expect(result.status == 0, "\(result.output)")
        // The device never leaves `checking`, so the second request waits for ever: the client must find that.
        #expect(result.output.contains("5 distinct states"), "\(result.output)")
        #expect(result.output.contains("DEADLOCK"), "\(result.output)")
    }

    @Test("Rule 1, checked by Swift: a wire names an action of the receiver")
    func wireToUnknownAction() throws {
        let result = try typeCheck(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .sleep)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """))
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:") && result.output.contains("sleep"), "\(result.output)")
    }

    @Test("Rule 1, checked by Swift: a wire's payload matches the receiving action's parameters")
    func wireWithMismatchedPayload() throws {
        let result = try typeCheck(WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, WiredSystemSourceFixture.logger],
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var logger = Logger()",
            wires: """
            Wire(\\.phone, .pairRequest, to: \\.logger, Logger.Action.Delivery.record)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """))
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:"), "\(result.output)")
    }

    @Test("Checked by Swift: a member declared elsewhere with a @Process is not a system member")
    func outsideMemberWithProcess() throws {
        let result = try typeCheck(WiredSystemSourceFixture.source(outside: [Self.worker],
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var worker = Worker()"))
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("SystemMemberMachine"), "\(result.output)")
    }

    private static let worker = """
        @TLAModel
        struct Worker {
            fileprivate(set) var done = false
            @Action mutating func finish() { done = true }
            @Process("worker") static func run() async throws {
                await finish()
            }
        }
        """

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

    @Test("A member with a @Process declared inside the system is reported at the member")
    func memberWithProcess() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, Self.worker],
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var worker = Worker()"),
            "A member with a @Process is not supported in a system yet")
    }

    @Test("A claim is not named after a built-in check")
    func claimNamedAfterBuiltInCheck() {
        expectDiagnostic(WiredSystemSourceFixture.source(extra: "@Invariant var NoQueueOverfill: Bool { true }"),
            "is not a built-in check")
    }
}
