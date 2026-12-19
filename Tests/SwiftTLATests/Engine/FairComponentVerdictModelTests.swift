@testable import SwiftTLA
import Testing

/// One component for the verdict: nodes numbered from one, the edges inside it, and fairness conditions.
private struct ComponentProblem: CustomStringConvertible {
    let edges: [[(target: Int, takes: [Bool])]]
    let strong: [Bool]
    let enabled: [[Bool]]

    var description: String {
        "edges \(edges.map { $0.map { "\($0.target)/\($0.takes)" } }) strong \(strong) enabled \(enabled)"
    }

    var configuration: FairComponentVerdict.Configuration {
        let flat = edges.joined()
        return .init(
            nodeCount: edges.count,
            offsets: edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: flat.map(\.target), conditionCount: strong.count, strong: strong,
            takes: Array(flat.map(\.takes).joined()), enabled: Array(enabled.joined()))
    }

    static func random(using generator: inout SeededGenerator) -> Self {
        let count = Int.random(in: 1...4, using: &generator)
        let conditions = Int.random(in: 0...3, using: &generator)
        func bits() -> [Bool] { (0..<conditions).map { _ in Int.random(in: 0..<3, using: &generator) == 0 } }
        return .init(
            edges: (1...count).map { _ in
                (0..<Int.random(in: 0...3, using: &generator)).map { _ in
                    (Int.random(in: 1...count, using: &generator), bits())
                }
            },
            strong: (0..<conditions).map { _ in Bool.random(using: &generator) },
            enabled: (1...count).map { _ in (0..<conditions).map { _ in Bool.random(using: &generator) } })
    }
}

private enum Decision: Equatable {
    case fair, unfair
    case reducible(Set<Int>)
}

/// What `LivenessChecker.fairComponents` decided about one component before the `FairComponentVerdict` machine
/// replaced it, with `isFair` as it was. Kept here only as the witness the generated machine is compared with.
private func handWrittenDecision(_ problem: ComponentProblem) -> Decision {
    let component = Set(1...problem.edges.count)
    func isFair(_ condition: Int) -> Bool {
        let taken = component.contains { state in problem.edges[state - 1].contains { $0.takes[condition] } }
        if taken { return true }
        let enabledStates = component.filter { problem.enabled[$0 - 1][condition] }
        return problem.strong[condition] ? enabledStates.isEmpty : enabledStates.count < component.count
    }
    if let action = problem.strong.indices.compactMap({ condition -> Int? in
        guard problem.strong[condition] else { return nil }
        return isFair(condition) ? nil : condition
    }).first {
        return .reducible(component.filter { !problem.enabled[$0 - 1][action] })
    }
    return problem.strong.indices.contains { !isFair($0) } ? .unfair : .fair
}

private func generatedDecision(_ problem: ComponentProblem) throws -> Decision {
    let state = try FairComponentVerdict.run(problem.configuration)
    switch state.verdict {
    case .fair: return .fair
    case .unfair: return .unfair
    case .reducible: return .reducible(state.remaining)
    case .undecided: Issue.record("undecided: \(problem)"); return .unfair
    }
}

/// The generated verdict is the one the hand-written code reached, and the model keeps its claims on small components.
struct FairComponentVerdictModelTests {
    @Test("a run reaches the hand-written verdict on seeded random components")
    func agreesWithTheHandWrittenVerdict() throws {
        var generator = SeededGenerator(state: 0xC0_3D1C7)
        var seen: Set<String> = []
        for _ in 0..<2_000 {
            let problem = ComponentProblem.random(using: &generator)
            let decision = try generatedDecision(problem)
            #expect(decision == handWrittenDecision(problem), "\(problem)")
            seen.insert("\(decision)".prefix(4).description)
        }
        // Every verdict occurs, so the agreement covers each branch.
        #expect(seen == ["fair", "unfa", "redu"])
    }

    @Test("the first strong condition that fails decides, and its enabled states are removed")
    func firstFailingStrongConditionDecides() throws {
        // Condition 1 is weak and fails; condition 2 is strong, enabled in node 2 and never taken.
        let problem = ComponentProblem(
            edges: [[(2, [false, false])], [(1, [false, false])]], strong: [false, true],
            enabled: [[true, false], [true, true]])
        #expect(try generatedDecision(problem) == .reducible([1]))
    }

    @Test("on a strongly connected component the verdict matches the fair cycles the cycle search finds")
    func agreesWithTheFairCyclesOfTheComponent() throws {
        var generator = SeededGenerator(state: 0xC0_3D1C9)
        for _ in 0..<1_000 {
            let random = ComponentProblem.random(using: &generator)
            // A cycle through every node makes the component strongly connected.
            let count = random.edges.count
            let conditions = random.strong.count
            let problem = ComponentProblem(
                edges: random.edges.enumerated().map { node, edges in
                    edges + [((node + 1) % count + 1, Array(repeating: false, count: conditions))]
                },
                strong: random.strong, enabled: random.enabled)
            let cycles = try (1...count).map { root in
                try generatedFairCycle(FairCycleProblem(
                    edges: problem.edges.enumerated().map { node, edges in
                        edges.map { FairCycleProblem.Edge(target: $0.target, rank: 1, takes: $0.takes) }
                            + [FairCycleProblem.Edge(target: node + 1, rank: 2,
                                                     takes: Array(repeating: false, count: conditions))]
                    },
                    strong: problem.strong, enabled: problem.enabled, required: [], root: root))
            }
            switch try generatedDecision(problem) {
            case .fair:
                // A walk through every node and edge is fair, so every node lies on a fair cycle.
                #expect(cycles.allSatisfy { $0 != nil }, "\(problem)")
            case .unfair:
                // A weak condition is enabled everywhere and never taken: no cycle inside the component is fair.
                #expect(cycles.allSatisfy { $0 == nil }, "\(problem)")
            case .reducible(let remaining):
                // No fair cycle visits a node where the failing strong condition is enabled.
                #expect(cycles.allSatisfy { cycle in cycle.map { Set($0.nodes).isSubset(of: remaining) } ?? true },
                        "\(problem)")
            }
        }
    }

    @Test("claims reject a false fair verdict, a wrong blocking weak condition, and a reduction that keeps enabled nodes")
    func rejectsCorruptedVerdict() throws {
        let blocked = ComponentProblem(edges: [[(1, [false, false])]], strong: [true, false],
                                       enabled: [[false, true]]).configuration
        var machine = try FairComponentVerdict.Machine.makeMachine(configuration: blocked)
        _ = try machine.runToCompletion(maximumSteps: blocked.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.state.verdict == .unfair)

        var falseFair = machine.state
        falseFair.verdict = .fair
        let wrongFairness = FairComponentVerdict.Machine._machineForRefinement(falseFair, configuration: blocked)
        #expect(try wrongFairness.violatedInvariants(checking: [.fairHasEveryConditionWitness], atLevel: 1)
            == [.fairHasEveryConditionWitness])

        var wrongCondition = machine.state
        wrongCondition.condition = 1
        let invalidBlocker = FairComponentVerdict.Machine._machineForRefinement(wrongCondition, configuration: blocked)
        #expect(try invalidBlocker.violatedInvariants(checking: [.unfairHasBlockingWeakCondition], atLevel: 1)
            == [.unfairHasBlockingWeakCondition])

        let reducible = ComponentProblem(edges: [[(2, [false])], [(1, [false])]], strong: [true],
                                         enabled: [[true], [false]]).configuration
        var reduced = try FairComponentVerdict.Machine.makeMachine(configuration: reducible)
        _ = try reduced.runToCompletion(maximumSteps: reducible.stepBound)
        #expect(try reduced.violatedInvariants(atLevel: 1).isEmpty)
        var notReduced = reduced.state
        notReduced.remaining = [1]
        let invalidReduction = FairComponentVerdict.Machine._machineForRefinement(notReduced, configuration: reducible)
        #expect(try invalidReduction.violatedInvariants(checking: [.reductionShrinksTheComponent], atLevel: 1)
            == [.reductionShrinksTheComponent])
    }

    @Test("the model keeps its invariants and always ends on small components")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0xC0_3D1C8)
        for _ in 0..<60 {
            let problem = ComponentProblem.random(using: &generator)
            let report = try FairComponentVerdict.Machine.ValidationScenario.run(
                "verdict", configuration: problem.configuration,
                checking: Set(FairComponentVerdict.Machine.Property.allCases)).checkReport(maximumStates: 10_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(problem): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied, "\(problem)")
        }
    }
}
