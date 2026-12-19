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
        try path.step(.tick)
        try path.step(.tick)
        try path.step(.deliver_meter_reading)
        try path.step(.deliver_meter_reading)
        #expect(try !path.isEnabled(.deliver_meter_reading))

        let report = try initial.checkReport(properties: [.bothRecorded], checkDeadlock: false, maximumStates: 1_000)
        guard case .reached? = report.goals[.bothRecorded] else {
            Issue.record("the log never stored both readings in order:\n\(report)")
            return
        }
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

    @Test("as: gives a passed-through action and a passed-through effect the system's own names")
    func renamedPassthroughs() throws {
        var system = try RenamedSplit.Interleaving.makeMachine()
        #expect(try system.isEnabled(.start))
        let outputs = try system.send(.start)
        #expect(outputs == [.done(())])
        #expect(try system.formalCall(for: .start).name == "start")
    }

    @Test("An ignored effect is dropped, and a passed-through effect leaves the system in the same step")
    func ignoredEffectLeavesNoOutput() throws {
        var quiet = try QuietSplit.Interleaving.makeMachine()
        #expect(try quiet.send(.split).isEmpty)
        #expect(quiet.snapshot.queues.allSatisfy { $0.isEmpty })

        // The splitter's second acknowledgement is the step that sends `bothBack`: the output is that step's.
        var loud = try SplitAndEcho.Interleaving.makeMachine()
        try loud.step(.split)
        try loud.step(.deliver_splitter_left)
        try loud.step(.deliver_splitter_right)
        try loud.step(.deliver_left_back)
        var context = CheckingContext(registers: SplitAndEcho.Interleaving.CheckingRegisters())
        let last = try loud.steps(checking: &context).filter { $0.action == .deliver_right_back }
        #expect(last.map { $0.outputs.map(\.signature) } == [["bothBack()"]])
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
            stored: WiredSystemSourceFixture.stored + "\n@Child private(set) var logger = Logger()",
            wires: """
            Wire(\\.phone, .pairRequest, to: \\.logger, Logger.Action.Delivery.record)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """))
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:"), "\(result.output)")
    }

    @Test("Checked by Swift: a member declared elsewhere with a Configuration is not a system member")
    func outsideMemberWithConfiguration() throws {
        let result = try typeCheck(WiredSystemSourceFixture.source(outside: [Self.worker],
            stored: WiredSystemSourceFixture.stored + "\n@Child private(set) var worker = Worker()",
            wires: WiredSystemSourceFixture.wires + "\nPassthrough(\\.worker, .finish)"))
        // The member cannot be made without its Configuration, and Swift says so first.
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("missing argument for parameter 'limit'"), "\(result.output)")
    }

    /// A model with a Configuration: `limit` is a `let` without a value.
    private static let worker = """
        @TLAModel
        struct Worker {
            let limit: Int
            fileprivate(set) var done = 0
            @Action mutating func finish() throws {
                try #when(done < limit)
                done += 1
            }
        }
        """

    /// The members of the default system in a file of their own, so that the system cannot read them.
    private static let membersFile = """
        import SwiftTLA
        import SwiftTLAMacros

        @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
        @Effects enum DeviceOut: Hashable, Sendable { case accepted }

        \(WiredSystemSourceFixture.phone)

        \(WiredSystemSourceFixture.device)
        """

    /// A system of the members in `membersFile`, with `wires`, and a client that uses it with `client`.
    private func typeCheckAcrossFiles(wires: String, client: String = "") throws -> (status: Int32, output: String) {
        let system = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Linked {
                \(WiredSystemSourceFixture.stored)

                @Wiring var wires: Wires<Self> {
                    \(wires)
                }
            }
            """
        let main = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    \(client)
                }
            }
            """
        return try runExternalGeneratedConsumer(files: [("Members.swift", Self.membersFile), ("System.swift", system),
            ("Client.swift", main)], run: false)
    }

    @Test("Checked by Swift: a wiring names every effect of every member, also of a member declared in another file")
    func forgottenEffect() throws {
        let result = try typeCheckAcrossFiles(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Passthrough(\\.phone, .tapPair)
            """)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:") && result.output.contains("_EveryEffect")
            && result.output.contains("'accepted'"), "\(result.output)")
    }

    @Test("Checked by Swift: an action that no Passthrough names cannot be sent from outside")
    func actionNotPassedThrough() throws {
        let passed = try typeCheckAcrossFiles(wires: WiredSystemSourceFixture.wires, client: """
            var system = try Linked.Interleaving.makeMachine()
            try system.step(.tapPair)
            """)
        #expect(passed.status == 0, "\(passed.output)")
        let result = try typeCheckAcrossFiles(wires: WiredSystemSourceFixture.wires, client: """
            var system = try Linked.Interleaving.makeMachine()
            try system.step(.paired)
            """)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:") && result.output.contains("paired"), "\(result.output)")
    }

    @Test("Checked by Swift: a passed-through effect is no action of the system")
    func effectIsNoAction() throws {
        let result = try typeCheckAcrossFiles(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Passthrough(\\.device, .accepted, as: "linked")
            Passthrough(\\.phone, .tapPair)
            """, client: """
            var system = try Linked.Interleaving.makeMachine()
            try system.step(.linked)
            """)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:"), "\(result.output)")
    }

    @Test("A public name is used once in a system")
    func duplicatePublicName() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: WiredSystemSourceFixture.wires + """

            Passthrough(\\.phone, .paired, as: "tapPair")
            """), "is used twice")
    }

    @Test("The name given with as: is a Swift identifier")
    func invalidPublicName() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            Passthrough(\\.phone, .tapPair, as: "tap pair")
            """), "is not a valid Swift identifier")
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            Passthrough(\\.phone, .tapPair, as: "default")
            """), "is not a valid Swift identifier")
    }

    @Test("An effect is named in one line of the wiring")
    func effectNamedInTwoWords() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: WiredSystemSourceFixture.wires + """

            Ignored(\\.device, .accepted)
            """), "is already named in the wiring")
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Passthrough(\\.device, .accepted)
            Ignored(\\.device, .accepted)
            Passthrough(\\.phone, .tapPair)
            """), "is already named in the wiring")
    }

    @Test("Rule 2: an effect has at most one wire")
    func effectWiredTwice() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """), "An effect has at most one wire")
    }

    @Test("A stored property that no wiring line names, in a model without actions of its own, is reported")
    func storedPropertyWithoutAction() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0"), "'count' is not named in the wiring")
    }

    @Test("Own state and actions next to the members compile as the model's own part")
    func ownStateAndAction() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0",
            extra: "@Action mutating func reset() { count = 0 }"), "is not supported yet")
    }

    @Test("A stored property the wiring names is marked @Child")
    func unmarkedMember() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: """
            private(set) var phone = Phone()
            @Child private(set) var device = Device()
            """), "Mark 'phone' @Child")
    }

    @Test("@Peer is refused until peers run on their own")
    func peerNotBuilt() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: """
            @Peer private(set) var phone = Phone()
            @Child private(set) var device = Device()
            """), "@Peer is not built yet")
    }

    @Test("Members in a dictionary are not supported yet")
    func dictionaryMembers() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\n@Child private(set) var phones: [Int: Phone] = [:]",
            wires: WiredSystemSourceFixture.wires + "\nPassthrough(\\.phones, .tapPair)"),
            "Members stored in a collection")
    }

    @Test("A wire delivers every message: it has no lossy: or unaccepted: argument")
    func lossyWire() {
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested, lossy: true)
            Wire(\\.device, .accepted, to: \\.phone, .paired)
            """), "A wire delivers every message")
        expectDiagnostic(WiredSystemSourceFixture.source(wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: \\.phone, .paired, unaccepted: .discard)
            """), "Remove 'unaccepted'")
    }

    @Test("A member with a Configuration built without its fields is reported at the member")
    func memberWithConfiguration() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, Self.worker],
            stored: WiredSystemSourceFixture.stored + "\n@Child private(set) var worker = Worker()",
            wires: WiredSystemSourceFixture.wires + "\nPassthrough(\\.worker, .finish)"),
            "The member 'worker' has a Configuration. Build it with a value for each configuration field")
    }

    @Test("A claim is not named after a built-in check")
    func claimNamedAfterBuiltInCheck() {
        expectDiagnostic(WiredSystemSourceFixture.source(extra: "@Invariant var NoQueueOverfill: Bool { true }"),
            "is not a built-in check")
    }
}
