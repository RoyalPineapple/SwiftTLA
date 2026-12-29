@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model supplies the answers for every ordering of each graph's arrivals and checks the verdict
/// against an independent enumeration of paths.
struct CheckerSelfCheckTests {
    private typealias Machine = CheckerSelfCheck.Interleaving

    private static let termination: Set<Machine.Property> = [
        .answers, .checker(.explore(.exploration(.terminates)))
    ]
    private static let allProgress = termination.union([
        .checker(.judge(.loops(.finishes))), .checker(.judge(.lassos(.answers)))
    ])

    private static func check(_ configuration: CheckerSelfCheck.Configuration) throws -> Int {
        let machine = try Machine.makeMachine(configuration: configuration)
        let all = Set(Machine.Property.allCases)
        let result = try machine.checkReport(properties: all, checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted(let graph) = result.outcome else {
            Issue.record("Incomplete self-check on \(configuration)\n\(result)")
            return 0
        }
        // Progress alone would miss a wrong answer or a contradictory report.
        let invariants = Set(Machine.invariantProperties)
        try #require(invariants.contains(.neverABug))
        try #require(invariants.allSatisfy { result.propertyResults[$0]?.observed == .satisfied },
                     "Safety on \(configuration)\n\(result)")
        try #require(Set(graph.temporalResults.keys) == Self.allProgress,
                     "Unexpected temporal selection on \(configuration)\n\(result)")
        for claim in Self.allProgress {
            try #require(graph.temporalResults[claim]?.status == .satisfied,
                         "Progress of \(claim) on \(configuration)\n\(result)")
        }
        return graph.stateCount
    }

    // Keep only four native searches in flight. One TLC instance checks the same batch.
    private static func checkBatch(_ inputs: [CheckerSelfCheck.Configuration]) async throws -> Int {
        try await withThrowingTaskGroup(of: [(Int, Int)].self, returning: Int.self) { group in
            for lane in 0..<4 {
                group.addTask {
                    var completed: [(Int, Int)] = []
                    for i in stride(from: lane, to: inputs.count, by: 4) {
                        try Task.checkCancellation()
                        completed.append((i, try check(inputs[i])))
                    }
                    return completed
                }
            }
            var completed: [(Int, Int)] = []
            for try await lane in group { completed += lane }
            try #require(completed.map { $0.0 }.sorted() == Array(inputs.indices))
            return completed.reduce(0) { $0 + $1.1 }
        }
    }

    private struct Batch {
        let id: String
        let inputs: [CheckerSelfCheck.Configuration]

        // Preserve the actual instance order, even when two batches have the same state total.
        func record(_ kind: String, states: Int) {
            let rows = inputs.map { c in
                "\(c.size).\(c.edges).\(c.initial).\(c.bad).\(c.goal).\(c.deadlock ? 1 : 0).\(c.budget).\(c.withholdConfirmation ? 1 : 0)"
            }
            print("Checker batch \(kind) \(id) \(states) \(rows.joined(separator: ","))")
        }
    }

    private static func batches() -> [Batch] {
        var result: [Batch] = []
        for size in 1...2 {
            let masks = 0..<(1 << size)
            // A batch fixes the edge mask and the low half or high half of the possible initial sets.
            for edges in 0..<(1 << (size * size)) {
                for start in stride(from: 0, to: masks.count, by: 2) {
                    var inputs: [CheckerSelfCheck.Configuration] = []
                    for initial in start..<(start + 2) {
                        for bad in masks {
                            for goal in masks {
                                for deadlock in [false, true] {
                                    for budget in 1...size {
                                        inputs.append(.init(size: size, edges: edges, initial: initial, bad: bad,
                                                            goal: goal, deadlock: deadlock, budget: budget,
                                                            withholdConfirmation: false))
                                    }
                                }
                            }
                        }
                    }
                    result.append(Batch(id: "checker-\(size)-\(edges)-\(start)", inputs: inputs))
                }
            }
        }
        return result
    }

    @Test("The Checker and exploration terminate for every one-state and two-state input")
    func smallGraphs() async throws {
        let batches = Self.batches()
        for size in 1...2 {
            var count = 0
            var total = 0
            for batch in batches where batch.inputs.first?.size == size {
                let states = try await Self.checkBatch(batch.inputs)
                batch.record("native", states: states)
                count += batch.inputs.count
                total += states
            }
            #expect(count == (size == 1 ? 32 : 4_096))
            print("Whole Checker size \(size): \(count) inputs, \(total) native states")
        }
    }

    @Test("TLC checks every progress claim on the same 34 Checker batches", .enabled(if: pinnedTLCIsInstalled))
    func comparesSmallGraphs() throws {
        let comparison = try CheckerTerminationBatch()
        let batches = Self.batches()
        try #require(batches.count == 34)
        for batch in batches {
            let states = try comparison.compare(batch.inputs, id: batch.id)
            batch.record("tlc", states: states)
        }
    }

    private func replay(_ trace: FairLassoWitness<Machine.Identity, Machine.Action?>,
                        on configuration: CheckerSelfCheck.Configuration) throws -> Machine {
        var machine = try Machine.makeMachine(configuration: configuration)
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
        let machine = try Machine.makeMachine(configuration: configuration)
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
