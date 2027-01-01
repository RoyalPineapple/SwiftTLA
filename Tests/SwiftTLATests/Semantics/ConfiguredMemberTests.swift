@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.GateRule
import Testing

/// Members with a Configuration: the model holding them builds each from its own configuration or from literals.
struct ConfiguredMemberTests {
    @Test("A model's configuration builds its members, and the check follows it", arguments: [(2, 3), (3, 4)])
    func configurationReachesMembers(ticks: Int, states: Int) throws {
        let report = try CheckRequest<_CheckedSubject<CountedTicks>>("ticks", configuration: .init(ticks: ticks),
            checking: Set(_CheckedSubject<CountedTicks>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // The tally notes each tick inside the tick's step: (0, 0), (1, 1), ... up to (ticks, ticks), one transition
        // into each state, the first from nowhere.
        #expect(graph.transitions.count == states, "\(report)")
    }

    @Test("A configured model runs: its members start from its configuration")
    func runs() throws {
        var machine = try _CheckedSubject<CountedTicks>(configuredWith: .init(ticks: 2))
        try machine.send(.tick)
        try machine.send(.tick)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "count < limit does not hold")) {
            try machine.send(.tick)
        }
        #expect(machine.configuration == CountedTicks.Configuration(ticks: 2))
    }

    @Test("Members built with literals need no configuration of the model holding them")
    func literalMembers() throws {
        let report = try CheckRequest<_CheckedSubject<LiteralTicks>>("literal",
            checking: Set(_CheckedSubject<LiteralTicks>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // As the configured model with two ticks: (0, 0), (1, 1), (2, 2).
        #expect(graph.transitions.count == 3, "\(report)")
    }

    // MARK: - Diagnostics

    private func source(_ body: String) -> String {
        """
            import SwiftTLA
            @TLAModel
            struct TickSource {
                @Outputs enum Output { case ticked }

                let limit: Int
                private(set) var count = 0
                @Action mutating func tick() throws {
                    try #when(count < limit)
                    count += 1
                    outputs.ticked()
                }
            }
            @TLAModel
            struct Holder {
            \(body)
                @Action mutating func tick() throws { try ticker.tick() }
                @Outputs(of: \\Self.ticker)
                private mutating func tickerSaid(_ output: TickSource.Output) {
                    switch output {
                    case .ticked: break
                    }
                }
            }
            """
    }

    private func diagnostic(_ body: String) -> String? {
        do {
            _ = try CompiledModel(source: source(body), declarationNamed: "Holder")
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

    @Test(arguments: [-1, 0, 2])
    func computedMemberConfiguration(_ limit: Int) throws {
        typealias M = _CheckedSubject<ProjectedTicks>
        let configuration = ProjectedTicks.Configuration(limit: limit)
        var machine = try M(configuredWith: configuration)
        for _ in 0..<(limit + 1) { try machine.send(.tick) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "count < limit does not hold")) {
            try machine.send(.tick)
        }

        let report = try CheckRequest<M>("projected", configuration: configuration,
            checking: Set(M.Property.allCases), deadlock: nil).checkReport(maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("unexpected exploration result: \(report)")
            return
        }
        let counts = try graph.states.map { snapshot in
            let model = try snapshot._systemModelForStep()
            #expect(model.ticker.limit == limit + 1)
            return model.ticker.count
        }
        #expect(counts.sorted() == Array(0...(limit + 1)))
    }

    @Test("The init of a model with members only sets its configuration and builds its members")
    func initDoesNothingElse() {
        expectDiagnostic("""
            let limit: Int
            @Owned private(set) var ticker: TickSource
            init(limit: Int) {
                self.limit = limit
                print(limit)
                ticker = TickSource(limit: limit)
            }
            """, "A line of `init` is `property = value` in the subset.")
    }

    @Test("A member is built in one place")
    func builtTwice() throws {
        let source = source("""
            let limit: Int
            @Owned private(set) var ticker = TickSource(limit: 1)
            init(limit: Int) {
                self.limit = limit
                ticker = TickSource(limit: limit)
            }
            """)
        let refusal = try #require(Gate.check(source: source, file: "Holder.swift").diagnostics.first)
        #expect(refusal.rule == .memberBuiltTwice)
        let declared = try #require(source.range(of: "@Owned private(set) var ticker"))
        #expect(refusal.line == source[..<declared.lowerBound].count { $0 == "\n" } + 1)
    }
}
