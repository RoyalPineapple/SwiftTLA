import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

/// Runs the committed machine the product runs to its end.
private func generatedWalk(_ successors: [[Int]], roots: [Int]) throws -> PostOrderClosure.State {
    var machine = try PostOrderClosure.Machine.makeMachine(configuration: .init(successors: successors, roots: roots))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(successors), roots \(roots)")
    #expect(try machine.enabledActions() == [.Terminating])
    return machine.state
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ successors: [[Int]], roots: [Int]) throws -> String? {
    let report = try CheckRequest<PostOrderClosure.Machine>(
        "walk", configuration: .init(successors: successors, roots: roots),
        checking: Set(PostOrderClosure.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// The root lists a test runs on `count` nodes: each single root, every node in order, and every node
/// in reverse order.
private func rootLists(count: Int) -> [[Int]] {
    (1...max(count, 1)).prefix(count).map { [$0] } + [Array(1...max(count, 1)).prefix(count).map { $0 },
                                                     Array((1...max(count, 1)).prefix(count).reversed())]
}

struct PostOrderClosureModelTests {
    @Test("the cycle is the exact stack suffix closed by the last edge read")
    func rejectsWrongClosedCycle() throws {
        let configuration = PostOrderClosure.Configuration(successors: [[2], [3], [2]], roots: [1])
        var machine = try PostOrderClosure.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(machine.state.cycle == [2, 3, 2])
        var wrong = machine.state
        wrong.cycle = [3, 2, 3]
        let corrupted = try PostOrderClosure.Machine._machineForRefinement(
            wrong, carrying: machine.snapshot._swiftTLACarried, configuration: configuration)
        #expect(try corrupted.violatedInvariants(checking: [.cycleIsClosingEdgeAndStackSuffix], atLevel: 1)
            == [.cycleIsClosingEdgeAndStackSuffix])
    }

    @Test("fixed cases: post-order, a repeated edge, a cycle behind a finished branch, a self-edge, roots in order")
    func walksFixedCases() throws {
        #expect(try generatedWalk([[2, 3], [3], []], roots: [1]).order == [3, 2, 1])
        #expect(try generatedWalk([[2, 2], []], roots: [1]).edges == [1, 2])
        let cycle = try generatedWalk([[2, 3], [], [4], [3]], roots: [1])
        #expect(cycle.order == [2])
        #expect(cycle.cycle == [3, 4, 3])
        #expect(try generatedWalk([[1]], roots: [1]).cycle == [1, 1])
        // Every node a root, in order: each comes after what it has an edge to.
        #expect(try generatedWalk([[3], [], [2]], roots: [1, 2, 3]).order == [2, 3, 1])
        #expect(try generatedWalk([[], [3], [2]], roots: [1, 2, 3]).cycle == [2, 3, 2])
        #expect(try generatedWalk([], roots: []).order == [])
    }

    @Test("a check of every graph of up to three nodes and every root list finds no violation and every run ends",
          arguments: 0...3)
    func checksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for roots in rootLists(count: count) {
                let defect = try violation(graph, roots: roots)
                #expect(defect == nil, "\(graph), roots \(roots): \(defect ?? "")")
            }
        }
    }

    @Test("a bundle reports the cycle the search meets first, after a finished branch, and the smallest unreachable module")
    func bundleReportsCycleAndUnreachableModule() {
        func file(_ name: String) -> TLAModuleFile { TLAModuleFile(name: name, tla: "---- MODULE \(name) ----\n====\n") }
        func dependency(_ from: String, _ to: String) -> TLAModuleBundle.ModuleDependency {
            .init(importingModule: from, importedModule: to, structuralPath: [from, to])
        }
        let cyclic = TLAModuleBundle.external(
            root: file("Root"), imports: ["A", "B", "C", "D"].map(file),
            dependencies: [dependency("Root", "C"), dependency("Root", "A"), dependency("A", "B"),
                           dependency("B", "C"), dependency("B", "A"), dependency("C", "D")])
        #expect(throws: TLAModuleBundleIntegrityError.cyclicModule(module: "A", path: ["A", "B", "A"])) {
            try cyclic.validateDeclaredClosure()
        }
        let unreachable = TLAModuleBundle.external(
            root: file("Root"), imports: ["Z", "B", "A"].map(file), dependencies: [dependency("Root", "Z")])
        #expect(throws: TLAModuleBundleIntegrityError.unreachableModule(module: "A", root: "Root")) {
            try unreachable.validateDeclaredClosure()
        }
    }

    @Test("a check rejects an edge or a root that names no node")
    func rejectsMalformedGraphs() throws {
        for configuration in [PostOrderClosure.Configuration(count: 1, offsets: [0, 1], targets: [2], roots: [1]),
                              PostOrderClosure.Configuration(count: 1, offsets: [0, 0], targets: [], roots: [2]),
                              PostOrderClosure.Configuration(count: 0, offsets: [0], targets: [], roots: [0])] {
            let scenario = CheckRequest<PostOrderClosure.Machine>(
                "malformed", configuration: configuration, checking: Set(PostOrderClosure.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
