import ModelRunSupport
@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model supplies the answers for every ordering of each graph's arrivals and checks the verdict
/// against an independent enumeration of paths.
struct CheckerTerminationTests {
    private typealias Machine = _CheckedSubject<CheckerSelfCheck>

    private static let allProgress: Set<Machine.Property> = [
        .answers, .checker(.explore(.exploration(.terminates))),
        .checker(.judge(.loops(.finishes))), .checker(.judge(.lassos(.answers)))
    ]

    private static func check(_ c: CheckerBatch.Input) throws -> Int {
        let configuration = CheckerSelfCheck.Configuration(
            size: c.size, edges: c.edges, initial: c.initial, bad: c.bad, goal: c.goal, deadlock: c.deadlock,
            budget: c.budget, withholdConfirmation: c.withholdConfirmation)
        let machine = try Machine(configuredWith: configuration)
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
    private static func checkBatch(_ inputs: [CheckerBatch.Input]) async throws -> Int {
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

    @Test("The Checker and exploration terminate for every one-state and two-state input")
    func smallGraphs() async throws {
        let batches = checkerBatches()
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
}
