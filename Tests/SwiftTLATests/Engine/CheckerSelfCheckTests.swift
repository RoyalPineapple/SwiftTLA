import ModelRunSupport
@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model supplies the answers for every ordering of each graph's arrivals and checks the verdict
/// against an independent enumeration of paths.
struct CheckerSelfCheckTests {
    private typealias Machine = _CheckedSubject<CheckerSelfCheck>

    private static let termination: Set<Machine.Property> = [
        .answers, .checker(.explore(.exploration(.terminates)))
    ]

    @Test("TLC checks every progress claim on the same 34 Checker batches", .enabled(if: pinnedTLCIsInstalled))
    func comparesSmallGraphs() throws {
        let comparison = try CheckerTerminationBatch()
        let batches = checkerBatches()
        try #require(batches.count == 34)
        for batch in batches {
            let states = try comparison.compare(batch.inputs, id: batch.id)
            batch.record("tlc", states: states)
        }
    }

    private func replay(_ trace: FairLassoWitness<Machine.Identity, Machine.Action?>,
                        on configuration: CheckerSelfCheck.Configuration) throws -> Machine {
        var machine = try Machine(configuredWith: configuration)
        try #require(!trace.cycleActions.isEmpty)
        try #require(trace.cycle.first == trace.cycle.last)
        try #require(trace.cycleActions.allSatisfy { $0 == nil })
        for (states, actions) in [(trace.prefix, trace.prefixActions), (trace.cycle, trace.cycleActions)] {
            try #require(states.count == actions.count + 1)
            try #require(states.first == machine.snapshot)
            for (action, expected) in zip(actions, states.dropFirst()) {
                if let action { try machine.step(action) }
                try #require(machine.snapshot == expected)
            }
        }
        let model = try machine._systemModel()
        try #require(model.verdict == 0)
        try #require(!model.noInitialStates)
        try #require(!model.bug)
        return machine
    }

    @Test("A missing replay confirmation lets exploration finish but prevents an answer")
    func stalledReplay() throws {
        // A stop at state 2 needs the edge 1 -> 2. A bad arrival would only replay the path to its source, 1.
        let configuration = CheckerSelfCheck.Configuration(size: 2, edges: 2, initial: 1, bad: 0,
                                                           goal: 0, deadlock: true, budget: 2, withholdConfirmation: true)
        let machine = try Machine(configuredWith: configuration)
        let report = try machine.checkReport(properties: Set(Machine.Property.allCases), checkDeadlock: false,
                                             maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Incomplete replay control\n\(report)")
            return
        }
        try #require(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.checker(.explore(.exploration(.terminates)))]?.status == .satisfied)
        let answer = try #require(graph.temporalResults[.answers])
        try #require(answer.status == .violated, "\(report)")
        let witness = try #require(answer.witness)
        #expect(witness.prefix.count > 1)
        let stalled = try replay(witness, on: configuration)
        let model = try stalled._systemModel()
        try #require(model.checker.explore.exploration.phase == .done)
        try #require(model.questions == [.confirm(from: 1, to: 2, edge: 1)])
        try #require(try stalled.successors().isEmpty)
    }

    @Test("Without fairness the caller may leave the Checker waiting forever")
    func unfairCaller() throws {
        let configuration = CheckerSelfCheck.Configuration(size: 1, edges: 0, initial: 1, bad: 0,
                                                           goal: 0, deadlock: false, budget: 1, withholdConfirmation: false)
        let report = try CheckRequest<Machine>("unfairCaller", configuration: configuration,
                                               checking: Self.termination, deadlock: nil, behavior: .initialAndNext)
            .checkReport(maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Incomplete negative control\n\(report)")
            return
        }
        for claim in Self.termination {
            let analysis = try #require(graph.temporalResults[claim])
            try #require(analysis.status == .violated, "\(claim)\n\(report)")
            let witness = try #require(analysis.witness)
            let waiting = try replay(witness, on: configuration)
            let model = try waiting._systemModel()
            if claim != .answers {
                try #require(model.checker.explore.exploration.phase != .done)
            }
            try #require(try !waiting.successors().isEmpty)
        }
    }
}
