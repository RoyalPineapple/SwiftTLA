@testable import SwiftTLA
import Testing

/// The generated fair cycle search finds the cycle the hand-written search found, that cycle is the shortest fair
/// closed walk in order when every walk is listed, and the model keeps its invariants and ends on small inputs.
struct FairCycleSearchModelTests {
    @Test("a run finds the cycle the hand-written search found, on seeded random problems")
    func agreesWithTheHandWrittenSearch() throws {
        var generator = SeededGenerator(state: 0xFA12_C7C1)
        for _ in 0..<1_500 {
            let problem = FairCycleProblem.random(nodes: 6, conditions: 3, using: &generator)
            #expect(try generatedFairCycle(problem) == handWrittenFairCycle(problem), "\(problem)")
        }
    }

    @Test("the cycle found is the first shortest fair closed walk when every walk is listed")
    func isTheShortestFairWalkInOrder() throws {
        var generator = SeededGenerator(state: 0x5EED_FA1C)
        for _ in 0..<600 {
            let problem = FairCycleProblem.random(nodes: 3, conditions: 2, using: &generator)
            let found = try generatedFairCycle(problem)
            let listed = enumeratedFairCycle(problem, limit: 6)
            if let listed {
                #expect(found == listed, "\(problem)")
            } else {
                #expect(found.map { $0.ranks.count > 6 } ?? true, "\(problem)")
            }
        }
    }

    @Test("a stutter at the root is the cycle when nothing is enabled there and nothing is required")
    func stutterIsTheShortestCycle() throws {
        let problem = FairCycleProblem(
            edges: [[.init(target: 2, rank: 1, takes: [true]), .init(target: 1, rank: 2, takes: [false])],
                    [.init(target: 1, rank: 1, takes: [false]), .init(target: 2, rank: 2, takes: [false])]],
            strong: [false], enabled: [[false], [true]], required: [], root: 1)
        #expect(try generatedFairCycle(problem) == FoundFairCycle(nodes: [1, 1], ranks: [2]))
    }

    @Test("a strong condition enabled on the cycle must be taken on it")
    func strongConditionNeedsItsAction() throws {
        // 1 -> 2 -> 1 enables the action in 2 without taking it; 1 -> 3 -> 1 takes it.
        let problem = FairCycleProblem(
            edges: [[.init(target: 2, rank: 1, takes: [false]), .init(target: 3, rank: 2, takes: [true])],
                    [.init(target: 1, rank: 1, takes: [false])],
                    [.init(target: 1, rank: 1, takes: [false])]],
            strong: [true], enabled: [[false], [true], [true]], required: [], root: 1)
        #expect(try generatedFairCycle(problem) == FoundFairCycle(nodes: [1, 3, 1], ranks: [2, 1]))
    }

    @Test("with no fair cycle the run ends without one")
    func noFairCycle() throws {
        let problem = FairCycleProblem(
            edges: [[.init(target: 1, rank: 2, takes: [false])]], strong: [false], enabled: [[true]],
            required: [], root: 1)
        #expect(try generatedFairCycle(problem) == nil)
    }

    @Test("the model keeps its invariants and always ends on small problems")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0xC1A1_0001)
        for _ in 0..<40 {
            let problem = FairCycleProblem.random(nodes: 3, conditions: 2, using: &generator)
            let report = try FairCycleSearch.Machine.ValidationScenario.run(
                "fair cycle", configuration: problem.configuration,
                checking: Set(FairCycleSearch.Machine.Property.allCases)).checkReport(maximumStates: 100_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(problem): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied, "\(problem)")
        }
    }
}
