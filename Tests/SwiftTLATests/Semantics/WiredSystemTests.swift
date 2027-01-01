@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.GateRule
import Testing

struct WiredSystemTests {
    @Test("The pairing model, with its members at file scope: each answer is taken inside the step that asks")
    func pairingMatchesHandWrittenSystem() throws {
        let report = try CheckRequest<_CheckedSubject<Pairing>>("pairing", checking: Set(_CheckedSubject<Pairing>.Property.allCases))
            .checkReport(maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(report.description.contains("pairedMeansBound"))
        #expect(Set(_CheckedSubject<Pairing>.Property.allCases) == [.pairedMeansBound, .requestIsAnswered])
        // The hand count. Every member is owned, so a tap runs the request, the check, the server's answer and the
        // device's answer inside one step: the phone ends paired with the device bound, or, when the server is
        // blocked, idle again with the device free. A state is (phone, device, blocked): (idle, free, no),
        // (paired, bound, no), (idle, free, yes), (paired, bound, yes): 4. Transitions: from the start `tapPair` and
        // `block`; from paired and not blocked `block` (the paired phone refuses `tapPair`); from idle and blocked
        // `tapPair` and `block`, each back to the same state; from paired and blocked `block`: 6.
        let edges = graph.transitions.values.reduce(0) { $0 + $1.count }
        #expect(graph.transitions.count == 4)
        #expect(edges == 6)
        let states = try Set(graph.transitions.keys.map { snapshot in
            let projection = try graph.formalProjection(of: snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            return ["phoneState", "deviceState", "serverBlocked"].map { fields[$0].map { "\($0)" } ?? "?" }
                .joined(separator: "/")
        })
        #expect(states.count == 4, "\(states)")
    }

    @Test("An output carries its value to the @Outputs method, in the step that makes it")
    func payloadWire() throws {
        var path = try _CheckedSubject<MeteredLog>(configuredWith: .init())
        try path.step(.tick)
        #expect(try path._systemModel().log.last == 1)
        try path.step(.tick)
        let model = try path._systemModel()
        #expect(model.log.last == 2 && model.log.total == 3)

        let report = try _CheckedSubject<MeteredLog>(configuredWith: .init()).checkReport(properties: [.bothRecorded, .inOrder],
            checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted = report.outcome, case .reached? = report.goals[.bothRecorded] else {
            Issue.record("the log never stored both readings in order:\n\(report)")
            return
        }
    }

    @Test("A member's invariant is checked in the system and reported under the member's role")
    func memberInvariantIsQualified() throws {
        #expect(_CheckedSubject<TickCounting>.propertyDisplayNames[.counter(.belowTwo)] == "counter.belowTwo")
        let report = try _CheckedSubject<TickCounting>(configuredWith: .init())
            .checkReport(properties: [.counter(.belowTwo)], checkDeadlock: false, maximumStates: 1_000)
        guard case .counterexample = report.outcome else {
            Issue.record("the counter reached two without a finding:\n\(report)")
            return
        }
        #expect(report.description.contains("counter.belowTwo"))
    }

    @Test("A forwarding action and an own output give the model public names of its own")
    func renamedPassthroughs() throws {
        let system = try _CheckedSubject<RenamedSplit>(configuredWith: .init())
        #expect(try system.isEnabled(.start))
        #expect(try system.formalCall(for: .start).name == "start")
    }

    @Test("A case that only breaks drops the output, and an own output leaves the model in the step that makes it")
    func ignoredEffectLeavesNoOutput() throws {
        var quiet = try _CheckedSubject<QuietSplit>(configuredWith: .init())
        #expect(try quiet.send(.split).isEmpty)
        let model = try quiet._systemModel()
        #expect(model.splitter.acknowledged == 2 && model.left.heard == 1 && model.right.heard == 1)

        // The splitter's two outputs, the echoes' answers and the splitter's `bothBack` are all taken inside the step
        // of `start`, whose output is the model's own `done`.
        var renamed = try _CheckedSubject<RenamedSplit>(configuredWith: .init())
        let start = try renamed.steps().filter { $0.action == .start }
        #expect(start.map { $0.outputs.map { $0.swiftText() } } == [["done"]])
        #expect(try renamed.send(.start) == [.done])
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

    private static let composedDiagnostic = "`CompiledModel` returns one native program. Check the composed system "
        + "through its authored model value. For TLA+ export, use the module gate through `swifttla-export`."

    @Test("CompiledModel reads a model with members and directs the caller to the composed machine or formal export")
    func defaultSourceReads() {
        expectDiagnostic(WiredSystemSourceFixture.source(), Self.composedDiagnostic)
    }

    @Test("A member model may be declared outside the model")
    func memberDeclaredOutside() {
        expectDiagnostic(WiredSystemSourceFixture.source(models: [WiredSystemSourceFixture.phone],
            outside: [WiredSystemSourceFixture.device]), Self.composedDiagnostic)
    }

    @Test("A model whose members are declared in another file runs in a client")
    func membersInAnotherFile() throws {
        let system = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Linked {
                \(WiredSystemSourceFixture.stored)

                \(Self.orderedBody)
            }
            """
        let client = """
            @_spi(Checking) import SwiftTLA

            @main struct Client {
                static func main() throws {
                    typealias Subject = _CheckedSubject<Linked>
                    guard let start = try Subject.initialMachines().first else { fatalError("no start") }
                    let report = try start.checkReport(properties: Set(Subject.Property.allCases),
                        checkDeadlock: true, maximumStates: 1_000)
                    guard case .counterexample(let witness) = report.outcome else { fatalError(report.description) }
                    precondition(witness.violations == [.deadlock])
                    precondition(witness.trace.map(\\.action) == [nil, .tapPair])
                    print("\\(report)")
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Members.swift", Self.membersFile), ("System.swift", system),
            ("Client.swift", client)])
        try #require(result.status == 0, "\(result.output)")
        // The tap, the device's check and the phone's pairing are one step. The device never leaves `checking`, so a
        // second tap is refused at its top and nothing else can run: the client must find that, after 2 states.
        #expect(result.output.contains("2 distinct states"), "\(result.output)")
        #expect(result.output.contains("DEADLOCK"), "\(result.output)")
    }

    @Test("Checked by Swift: an @Outputs method calls an action the member has")
    func handlerCallsUnknownAction() throws {
        let result = try typeCheck(WiredSystemSourceFixture.source(body: [WiredSystemSourceFixture.tapPair, """
            @Outputs(of: \\Self.phone)
            private mutating func phoneSaid(_ output: Phone.Output) throws {
                switch output {
                case .pairRequest: try device.sleep()
                }
            }
            """, WiredSystemSourceFixture.deviceSaid].joined(separator: "\n")))
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.split(separator: "\n").contains {
            $0.contains(": error:") && $0.contains("has no member 'sleep'")
        }, "\(result.output)")
    }

    @Test("Checked by Swift: a member declared elsewhere with a Configuration is built with its fields")
    func outsideMemberWithConfiguration() throws {
        let result = try typeCheck(WiredSystemSourceFixture.source(outside: [Self.worker],
            stored: WiredSystemSourceFixture.stored + "\n@Owned private(set) var worker = Worker()",
            extra: "@Action mutating func finish() throws { try worker.finish() }"))
        // The member cannot be made without its Configuration: the gate says so at the member.
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error: Supply the member's 'limit' setting."), "\(result.output)")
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

    /// The members of the default model in a file of their own, so that the model cannot read them.
    /// The phone and the device in a file of their own. The phone's `paired` takes the device's answer without a test,
    /// so the step a tap starts cannot say no after the phone writes: refusing after a write does not build.
    private static let membersFile = """
        @_spi(Checking) import SwiftTLA
        import SwiftTLAMacros

        \(WiredSystemSourceFixture.phone.replacingOccurrences(of: """
            @Action mutating func paired() throws {
                try #when(waiting)
        """, with: """
            @Action mutating func paired() {
        """))

        \(WiredSystemSourceFixture.device)
        """

    /// The tap, tested at the top: the device must not be checking already, which is the one way the step it starts
    /// could say no after the phone writes.
    private static let orderedTap = """
        @Action mutating func tapPair() throws {
            try #when(!device.checking)
            try phone.tapPair()
        }
        """

    private static let orderedBody = """
        \(orderedTap)
        \(WiredSystemSourceFixture.phoneSaid)
        @Outputs(of: \\Self.device)
        private mutating func deviceSaid(_ output: Device.Output) {
            switch output {
            case .accepted: phone.paired()
            }
        }
        """

    /// A model of the members in `membersFile`, with `body`, and a client that uses it with `client`.
    private func typeCheckAcrossFiles(body: String, client: String = "") throws -> (status: Int32, output: String) {
        let system = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Linked {
                \(WiredSystemSourceFixture.stored)

                \(body)
            }
            """
        let main = """
            @_spi(Checking) import SwiftTLA

            @main struct Client {
                static func main() throws {
                    \(client)
                }
            }
            """
        return try runExternalGeneratedConsumer(files: [("Members.swift", Self.membersFile), ("System.swift", system),
            ("Client.swift", main)], run: false)
    }

    @Test("Checked by Swift: an @Outputs method's switch names every output, also of a member in another file")
    func forgottenEffect() throws {
        let result = try typeCheckAcrossFiles(body: [Self.orderedTap, WiredSystemSourceFixture.phoneSaid,
            """
            @Outputs(of: \\Self.device)
            private mutating func deviceSaid(_ output: Device.Output) {
                switch output {
                }
            }
            """].joined(separator: "\n"))
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error: switch must be exhaustive"), "\(result.output)")
        #expect(result.output.contains("note: add missing case: '.accepted'"), "\(result.output)")
    }

    @Test("Checked by Swift: a member with outputs has an @Outputs method, reported at the member")
    func memberWithoutHandler() throws {
        let source = WiredSystemSourceFixture.source(body: [WiredSystemSourceFixture.tapPair,
            WiredSystemSourceFixture.phoneSaid].joined(separator: "\n"))
        let gate = try runGateOnly(files: [("System.swift", source)])
        #expect(gate.status != 0)
        #expect(gate.output.contains("error: `device` has outputs: take them in an `@Outputs(of: \\Self.device)` method."), "\(gate.output)")
        // Built as a package builds it, the gate's refusal is what the author reads first.
        let result = try typeCheck(source)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error: `device` has outputs: take them in an `@Outputs(of: \\Self.device)` method."),
            "\(result.output)")
    }

    @Test("Checked by Swift: only the model's own actions are its inputs")
    func actionNotForwarded() throws {
        let passed = try typeCheckAcrossFiles(body: Self.orderedBody, client: """
            var system = try _CheckedSubject<Linked>(configuredWith: .init())
            try system.step(.tapPair)
            """)
        #expect(passed.status == 0, "\(passed.output)")
        let result = try typeCheckAcrossFiles(body: Self.orderedBody, client: """
            var system = try _CheckedSubject<Linked>(configuredWith: .init())
            try system.step(.paired)
            """)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.split(separator: "\n").contains {
            $0.contains(": error:") && $0.contains("has no member 'paired'")
        }, "\(result.output)")
    }

    @Test("A member has one @Outputs method")
    func twoHandlers() {
        expectDiagnostic(WiredSystemSourceFixture.source(extra: """
            @Outputs(of: \\Self.device)
            private mutating func deviceAgain(_ output: Device.Output) {
                switch output {
                case .accepted: break
                }
            }
            """), "'device' already has an @Outputs method")
    }

    @Test("An @Outputs method takes one output, returns nothing and is not async")
    func handlerForm() {
        expectDiagnostic(WiredSystemSourceFixture.source(body: [WiredSystemSourceFixture.tapPair,
            WiredSystemSourceFixture.phoneSaid, """
            @Outputs(of: \\Self.device)
            private mutating func deviceSaid(_ output: Device.Output, again: Bool) {}
            """].joined(separator: "\n")), "one parameter, the member's output")
        expectDiagnostic(WiredSystemSourceFixture.source(body: [WiredSystemSourceFixture.tapPair,
            WiredSystemSourceFixture.phoneSaid, """
            @Outputs(of: \\Self.device)
            private mutating func deviceSaid(_ output: Device.Output) async {}
            """].joined(separator: "\n")), "one parameter, the member's output")
        expectDiagnostic(WiredSystemSourceFixture.source(body: [WiredSystemSourceFixture.tapPair,
            WiredSystemSourceFixture.phoneSaid, """
            @Outputs(of: \\Self.device, capacity: 2)
            private mutating func deviceSaid(_ output: Device.Output) {
                switch output {
                case .accepted: break
                }
            }
            """].joined(separator: "\n")), "A linked member's capacity is on its mark: @Linked(capacity: 2)")
    }

    @Test("Own state and actions next to the members compile as the model's own part")
    func ownStateAndAction() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0",
            extra: "@Action mutating func reset() { count = 0 }"), Self.composedDiagnostic)
    }

    @Test("Members in a dictionary are keyed by MemberID")
    func dictionaryMembers() {
        expectDiagnostic(WiredSystemSourceFixture.source(
            stored: WiredSystemSourceFixture.stored + "\n@Owned private(set) var phones: [Int: Phone] = [:]"),
            "Hold many copies of one model in a dictionary keyed by the ids the app makes")
    }

    @Test("A member with a Configuration built without its fields is reported at the member")
    func memberWithConfiguration() throws {
        let source = WiredSystemSourceFixture.source(
            models: [WiredSystemSourceFixture.phone, WiredSystemSourceFixture.device, Self.worker],
            stored: WiredSystemSourceFixture.stored + "\n@Owned private(set) var worker = Worker()",
            extra: "@Action mutating func finish() throws { try worker.finish() }")
        let refusal = try #require(Gate.check(source: source, file: "Linked.swift").diagnostics.first)
        #expect(refusal.rule == .memberSetting)
        let built = try #require(source.range(of: "Worker()"))
        #expect(refusal.line == source[..<built.lowerBound].count { $0 == "\n" } + 1)
    }

    @Test("A claim is not named after a built-in check")
    func claimNamedAfterBuiltInCheck() {
        expectDiagnostic(WiredSystemSourceFixture.source(extra: "@Invariant var NoQueueOverfill: Bool { true }"),
            "is not a built-in check")
    }
}
