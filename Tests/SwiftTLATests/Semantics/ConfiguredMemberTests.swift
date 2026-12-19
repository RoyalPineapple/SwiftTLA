import SwiftTLA
import SwiftTLACompiler
import Testing

/// Members with a Configuration: the model holding them builds each from its own configuration or from literals.
struct ConfiguredMemberTests {
    @Test("A model's configuration builds its members, and the check follows it", arguments: [(2, 5), (3, 7)])
    func configurationReachesMembers(ticks: Int, states: Int) throws {
        let report = try CountedTicks.Machine.ValidationScenario.run("ticks", configuration: .init(ticks: ticks),
            checking: Set(CountedTicks.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.transitions.count == states, "\(report)")
    }

    @Test("A configured model runs: its members start from its configuration")
    func runs() throws {
        var machine = try CountedTicks.Machine.makeMachine(configuration: .init(ticks: 2))
        try machine.send(.tick)
        try machine.send(.tick)
        #expect(throws: (any Error).self) { try machine.send(.tick) }
        #expect(machine.configuration == CountedTicks.Configuration(ticks: 2))
    }

    @Test("Members built with literals need no configuration of the model holding them")
    func literalMembers() throws {
        let report = try LiteralTicks.Machine.ValidationScenario.run("literal",
            checking: Set(LiteralTicks.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.transitions.count == 5, "\(report)")
    }

    // MARK: - Diagnostics

    private func diagnostic(_ body: String) -> String? {
        let source = """
            import SwiftTLA
            @TLAModel(effects: TickSourceOut.self)
            struct TickSource {
                let limit: Int
                private(set) var count = 0
                @Action mutating func tick() throws {
                    try #when(count < limit)
                    count += 1
                    effects.ticked()
                }
            }
            @Effects enum TickSourceOut { case ticked }
            @TLAModel
            struct Holder {
            \(body)
                @Wiring var wires: Wires<Self> {
                    Ignored(\\.ticker, .ticked)
                    Passthrough(\\.ticker, .tick)
                }
            }
            """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Holder")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    private func expectDiagnostic(_ body: String, _ expected: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let message = diagnostic(body) else {
            Issue.record("the model compiled, expected: \(expected)", sourceLocation: sourceLocation)
            return
        }
        #expect(message.contains(expected), "\(message)", sourceLocation: sourceLocation)
    }

    @Test("The init of a model with members only sets its configuration and builds its members")
    func initDoesNothingElse() {
        expectDiagnostic("""
            let limit: Int
            @Child private(set) var ticker: TickSource
            init(limit: Int) {
                self.limit = limit
                ticker = TickSource(limit: limit + 1)
            }
            """, "neither")
        expectDiagnostic("""
            let limit: Int
            @Child private(set) var ticker: TickSource
            init(limit: Int) {
                self.limit = limit
                print(limit)
                ticker = TickSource(limit: limit)
            }
            """, "does nothing else")
    }

    @Test("A member is built in one place")
    func builtTwice() {
        expectDiagnostic("""
            let limit: Int
            @Child private(set) var ticker = TickSource(limit: 1)
            init(limit: Int) {
                self.limit = limit
                ticker = TickSource(limit: limit)
            }
            """, "Build it in one place")
    }
}
