@_spi(Checking) import SwiftTLA
import Testing

/// A client of a process model sends the generated turns. The process function and its steps are private, so a client
/// cannot call them: AuthoringRestrictionTests checks that rule.
struct ProcessClientBoundaryTests {
    private static let processSource = """
        @_spi(Checking) import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        public struct ClientCounter {
            private(set) public var count = 0

            public init() {}

            @TLAName("Count") @Process private static func run() async throws {
                try await advance()
                try await finish()
            }

            @Step private mutating func advance() { count += 1 }

            @Step private func finish() {}
        }
        """

    @Test("External clients send generated turns")
    func generatedProcessRemainsCallable() throws {
        let client = """
            @_spi(Checking) import SwiftTLA

            @main struct Client {
                static func main() async throws {
                    var machine = try ClientCounter(configuredWith: .init())
                    let enabled = try machine.enabledActions()
                    precondition(enabled == [.advance])
                    try machine.step(.advance)
                    precondition(machine.count == 1)
                    try machine.step(.finish)
                    let remaining = try machine.enabledActions()
                    precondition(remaining == [.Terminating] && machine.count == 1)
                    print("generated turn committed")
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Counter.swift", Self.processSource), ("Client.swift", client)])
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("generated turn committed"))
    }

    /// A GAP TODAY, not a rule: an ordinary `async` method beside a process is plain Swift that the app may call, but
    /// the gate reads every `async` method of a process model as a procedure and refuses it at its name, saying what a
    /// procedure is. A package with the gate plugin does not build the model until the gate tells the two apart.
    @Test("The gate refuses an ordinary async method of a process model, at its name")
    func ordinaryAsyncMethodIsRefused() throws {
        let source = Self.processSource.replacingOccurrences(of: "@Step private func finish() {}",
            with: "@Step private func finish() {}\n\n    public func label() async -> String { \"counter\" }")
        let gate = try runGateOnly(files: [("Counter.swift", source)])
        #expect(gate.status != 0, "\(gate.output)")
        #expect(gate.output.contains(
            "Counter.swift:19:17: error: A procedure is a `private func name() async throws` and may return a value."),
            "\(gate.output)")
    }

    @Test("A disabled guard has no edge while an enabled no-op has a labeled self-loop")
    func disabledGuardAndEnabledNoOp() throws {
        let source = #"""
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct GuardBoundary {
                private(set) var value: Int = #anyOf(0...1)

                @Action mutating func guarded() throws { try #when(value == 1) }
                @Action mutating func idle() {}
            }

            @main struct Client {
                static func main() throws {
                    for value in 0...1 {
                        var machine = try GuardBoundary(validating: .init(value: value))
                        let before = machine.snapshot
                        let expected: Set<GuardBoundary.Action> = value == 0 ? [.idle] : [.guarded, .idle]
                        let enabled = try machine.enabledActions()
                        precondition(Set(enabled) == expected)
                        let guarded = try machine.isEnabled(.guarded)
                        let idle = try machine.isEnabled(.idle)
                        precondition(guarded == (value == 1) && idle)

                        let report = try machine.checkReport(properties: [], checkDeadlock: true, maximumStates: 2)
                        guard case .exhausted(let graph) = report.outcome else {
                            preconditionFailure("Expected the checker to exhaust the one-state graph")
                        }
                        precondition(graph.transitions.count == 1 && graph.deadlockedStates.isEmpty)
                        let edges = graph.transitions[before] ?? []
                        precondition(edges.count == expected.count)
                        precondition(Set(edges.map(\.action)) == expected)
                        precondition(edges.allSatisfy { $0.target == before })

                        if value == 0 {
                            do {
                                try machine.step(.guarded)
                                preconditionFailure("The disabled action committed")
                            } catch {
                                precondition(error == Refusal(reason: "value == 1 does not hold"))
                            }
                        } else {
                            try machine.step(.guarded)
                        }
                        precondition(machine.snapshot == before)
                        try machine.step(.idle)
                        precondition(machine.snapshot == before)
                    }
                    print("disabled guard and enabled no-op distinguished")
                }
            }
            """#
        let result = try runExternalGeneratedConsumer(source)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("disabled guard and enabled no-op distinguished"))
    }
}
