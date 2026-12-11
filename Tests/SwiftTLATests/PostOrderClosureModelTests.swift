import Foundation
@testable import SwiftTLA
import Testing

/// What a depth-first search from roots taken in order reports: the nodes in the order they were entered and
/// finished, the edges read (positions in the flattened successor lists, from one), the edge each node
/// was entered by (zero for a root and for a node not entered), and the first cycle met.
private struct Walk: Equatable, CustomStringConvertible {
    var preorder: [Int] = []
    var order: [Int] = []
    var edges: [Int] = []
    var foundBy: [Int]
    var cycle: [Int] = []

    var description: String {
        "preorder \(preorder), order \(order), edges \(edges), foundBy \(foundBy), cycle \(cycle)"
    }
}

/// Runs the committed machine the product runs to its end.
private func generatedWalk(_ successors: [[Int]], roots: [Int]) throws -> Walk {
    var machine = try PostOrderClosure.Machine.makeMachine(configuration: .init(successors: successors, roots: roots))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(successors), roots \(roots)")
    #expect(try machine.enabledActions() == [.Terminating])
    return Walk(preorder: machine.state.preorder, order: machine.state.order, edges: machine.state.edges,
                foundBy: machine.state.foundBy, cycle: machine.state.cycle)
}

/// The recursive search `FormalModuleClosure.resolve` and `TLAModuleBundle.validateDeclaredClosure` ran
/// before the `PostOrderClosure` machine replaced them, over node numbers, started from each root in
/// turn that it has not visited. Kept here only as the witness.
private func handWrittenWalk(_ successors: [[Int]], roots: [Int]) -> Walk {
    struct Cycle: Error { let path: [Int] }
    let offsets = successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) }
    var walk = Walk(foundBy: Array(repeating: 0, count: successors.count))
    var visited: Set<Int> = []
    var active: [Int] = []
    func visit(_ node: Int) throws {
        if let cycleStart = active.firstIndex(of: node) {
            throw Cycle(path: Array(active[cycleStart...]) + [node])
        }
        guard visited.insert(node).inserted else { return }
        walk.preorder.append(node)
        active.append(node)
        defer { active.removeLast() }
        for (index, target) in successors[node - 1].enumerated() {
            let edge = offsets[node - 1] + index + 1
            walk.edges.append(edge)
            if !visited.contains(target) { walk.foundBy[target - 1] = edge }
            try visit(target)
        }
        walk.order.append(node)
    }
    do {
        for root in roots where !visited.contains(root) {
            try visit(root)
        }
    } catch let cycle as Cycle {
        walk.cycle = cycle.path
    } catch {
        Issue.record("unexpected \(error)")
    }
    return walk
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ successors: [[Int]], roots: [Int]) throws -> String? {
    let report = try PostOrderClosure.Machine.ValidationScenario.run(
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

/// The generated depth-first search the module closures and the initialization order run enters, reads
/// and finishes nodes exactly as the recursive search did, stops at the same cycle, and keeps its
/// invariants on every small graph.
struct PostOrderClosureModelTests {
    @Test("a run enters, reads and finishes nodes as the recursive search did, on every graph of up to four nodes and every root list",
          arguments: 0...4)
    func walksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            let reversed = graph.map { Array($0.reversed()) }
            for roots in rootLists(count: count) {
                #expect(try generatedWalk(graph, roots: roots) == handWrittenWalk(graph, roots: roots), "\(graph), roots \(roots)")
                #expect(try generatedWalk(reversed, roots: roots) == handWrittenWalk(reversed, roots: roots),
                        "\(reversed), roots \(roots)")
            }
        }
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

    @Test("runs agree with the recursive search on seeded random graphs and root lists, with repeated and unordered edges")
    func walksRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xDF5_0DE4)
        for round in 0..<300 {
            let count = Int.random(in: 1...40, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 3 != 0, using: &generator)
                .map { targets in (targets + targets.prefix(1)).shuffled(using: &generator) }
            let roots = (0..<Int.random(in: 1...4, using: &generator)).map { _ in Int.random(in: 1...count, using: &generator) }
                + (round % 2 == 0 ? Array(1...count) : [])
            #expect(try generatedWalk(graph, roots: roots) == handWrittenWalk(graph, roots: roots), "\(graph), roots \(roots)")
        }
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
            let scenario = PostOrderClosure.Machine.ValidationScenario.run(
                "malformed", configuration: configuration, checking: Set(PostOrderClosure.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
