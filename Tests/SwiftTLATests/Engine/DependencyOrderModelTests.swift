import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// Runs the committed machine the compiler runs to its end. Returns the order, the cycle and the steps.
private func generatedOrder(_ dependencies: [[Int]]) throws -> (order: [Int], cycle: [Int], steps: Int) {
    var machine = try DependencyOrder.Machine.makeMachine(configuration: .init(dependencies: dependencies))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(dependencies)")
    #expect(try machine.enabledActions() == [.Terminating])
    return (machine.state.order, machine.state.cycle, steps)
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ dependencies: [[Int]]) throws -> String? {
    let report = try DependencyOrder.Machine.ValidationScenario.run(
        "order", configuration: .init(dependencies: dependencies),
        checking: Set(DependencyOrder.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

private let fixedGraphs: [[[Int]]] = [
    [],
    [[]],
    [[1]],
    // Declaration order wins among ready declarations: 3 before 2 only when 2 waits for 3.
    [[], [3], []],
    [[3], [], [2]],
    // A cycle behind a ready declaration, and the walk takes the first unplaced dependency.
    [[], [3, 4], [2], [3]],
    // The walk meets a declaration twice after a tail.
    [[2], [3], [4], [2]],
    // A chain in reverse declaration order.
    [[2], [3], [4], [5], []]
]

/// The generated ordering the compiler runs agrees with the hand-written one it replaced, and every
/// reachable state of the model keeps its invariants on every small graph.
struct DependencyOrderModelTests {
    @Test("the first repeated path suffix cannot be replaced with a rotation of the same legal cycle")
    func rejectsWrongCycleStart() throws {
        let configuration = DependencyOrder.Configuration(dependencies: [[2], [3], [2]])
        var machine = try DependencyOrder.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(machine.state.cycle == [2, 3, 2])
        var wrong = machine.state
        wrong.cycle = [3, 2, 3]
        let corrupted = DependencyOrder.Machine._machineForRefinement(wrong, configuration: configuration)
        #expect(try corrupted.violatedInvariants(checking: [.cycleIsFirstRepeatedPathSuffix], atLevel: 1)
            == [.cycleIsFirstRepeatedPathSuffix])
    }

    @Test("a run gives the order and the cycle the hand-written ordering gave, on every graph of up to four declarations",
          arguments: 0...4)
    func ordersEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            let generated = try generatedOrder(graph)
            let witness = handWrittenInitializationOrder(graph)
            #expect(generated.order == witness.order && generated.cycle == witness.cycle, "\(graph)")
        }
    }

    @Test("a run gives what the hand-written ordering gave, on fixed and seeded random graphs")
    func ordersFixedAndRandomGraphs() throws {
        for graph in fixedGraphs {
            let generated = try generatedOrder(graph)
            let witness = handWrittenInitializationOrder(graph)
            #expect(generated.order == witness.order && generated.cycle == witness.cycle, "\(graph)")
        }
        #expect(try generatedOrder(fixedGraphs[4]).order == [2, 3, 1])
        #expect(try generatedOrder(fixedGraphs[5]).cycle == [2, 3, 2])
        #expect(try generatedOrder(fixedGraphs[6]).cycle == [2, 3, 4, 2])

        var generator = SeededGenerator(state: 0x0DE9_0DE5)
        for round in 0..<300 {
            let graph = NumberedDependencies.random(count: Int.random(in: 0...60, using: &generator),
                density: Int.random(in: 0...4, using: &generator), acyclic: round % 3 != 0, using: &generator)
            let generated = try generatedOrder(graph)
            let witness = handWrittenInitializationOrder(graph)
            #expect(generated.order == witness.order && generated.cycle == witness.cycle, "\(graph)")
        }
    }

    @Test("a check of every graph of up to three declarations finds no violation and every run ends",
          arguments: 0...3)
    func checksEverySmallGraph(count: Int) throws {
        let graphs = NumberedDependencies.all(count: count)
        #expect(graphs.count == 1 << (count * count))
        for graph in graphs {
            let defect = try violation(graph)
            #expect(defect == nil, "\(graph): \(defect ?? "")")
        }
    }

    @Test("a check rejects dependencies that do not increase or name no declaration")
    func rejectsMalformedDependencies() throws {
        for configuration in [DependencyOrder.Configuration(count: 2, offsets: [0, 2, 2], targets: [2, 1]),
                              DependencyOrder.Configuration(count: 1, offsets: [0, 1], targets: [2])] {
            let scenario = DependencyOrder.Machine.ValidationScenario.run(
                "malformed", configuration: configuration, checking: Set(DependencyOrder.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
