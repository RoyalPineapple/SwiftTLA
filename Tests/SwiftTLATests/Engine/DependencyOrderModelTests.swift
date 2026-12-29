import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// Runs the committed machine the compiler runs to its end. Returns the order, the cycle and the steps.
private func generatedOrder(_ dependencies: [[Int]]) throws -> (order: [Int], cycle: [Int], steps: Int) {
    var machine = try DependencyOrder.makeMachine(configuration: .init(dependencies: dependencies))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(dependencies)")
    #expect(try machine.enabledActions() == [.Terminating])
    return (machine.order, machine.cycle, steps)
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ dependencies: [[Int]]) throws -> String? {
    let report = try CheckRequest<DependencyOrder>(
        "order", configuration: .init(dependencies: dependencies),
        checking: Set(DependencyOrder.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

struct DependencyOrderModelTests {
    @Test("the first repeated path suffix cannot be replaced with a rotation of the same legal cycle")
    func rejectsWrongCycleStart() throws {
        let configuration = DependencyOrder.Configuration(dependencies: [[2], [3], [2]])
        var machine = try DependencyOrder.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(machine.cycle == [2, 3, 2])
        let corrupted = try machine.replacing(cycle: [3, 2, 3])
        #expect(try corrupted.violatedInvariants(checking: [.cycleIsFirstRepeatedPathSuffix], atLevel: 1)
            == [.cycleIsFirstRepeatedPathSuffix])
    }

    @Test("declaration order breaks ties among ready nodes and cycles exclude their incoming tails")
    func ordersReadyNodesAndReportsCycles() throws {
        #expect(try generatedOrder([[], [3], []]).order == [1, 3, 2])
        #expect(try generatedOrder([[3], [], [2]]).order == [2, 3, 1])
        #expect(try generatedOrder([[], [3, 4], [2], [3]]).cycle == [2, 3, 2])
        #expect(try generatedOrder([[2], [3], [4], [2]]).cycle == [2, 3, 4, 2])
        #expect(try generatedOrder([[2], [3], [4], [5], []]).order == [5, 4, 3, 2, 1])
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
            let scenario = CheckRequest<DependencyOrder>(
                "malformed", configuration: configuration, checking: Set(DependencyOrder.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }

    @Test("a run whose offsets go back down fails the assumption instead of reading past the targets")
    func refusesOffsetsThatGoBack() throws {
        let machine = try DependencyOrder.makeMachine(configuration: .init(count: 2, offsets: [0, 5, 0], targets: []))
        #expect(try !machine.assumptionsHold())
    }
}

private extension DependencyOrder {
    func replacing(cycle cycleValue: [Int]? = nil) throws -> Self {
        let altered = Self(count: count, offsets: offsets, targets: targets, rank: rank, onPath: onPath,
            order: order, lowest: lowest, candidate: candidate, edge: edge, path: path, cursor: cursor,
            cycle: cycleValue ?? cycle)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried, configuration: configuration)
    }
}
