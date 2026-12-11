import Foundation
@testable import SwiftTLA
import Testing

/// What a depth-first search from a root reports: the nodes in the order they were entered and
/// finished, the edges read (positions in the flattened successor lists, from one), the edge each node
/// was entered by (zero for the root and for a node not entered), and the first cycle met.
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
private func generatedWalk(_ successors: [[Int]], root: Int) throws -> Walk {
    var machine = try PostOrderClosure.Machine.makeMachine(configuration: .init(successors: successors, root: root))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(successors), root \(root)")
    #expect(try machine.enabledActions() == [.Terminating])
    return Walk(preorder: machine.state.preorder, order: machine.state.order, edges: machine.state.edges,
                foundBy: machine.state.foundBy, cycle: machine.state.cycle)
}

/// The recursive search `FormalModuleClosure.resolve` and `TLAModuleBundle.validateDeclaredClosure` ran
/// before the `PostOrderClosure` machine replaced them, over node numbers. Kept here only as the witness.
private func handWrittenWalk(_ successors: [[Int]], root: Int) -> Walk {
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
        try visit(root)
    } catch let cycle as Cycle {
        walk.cycle = cycle.path
    } catch {
        Issue.record("unexpected \(error)")
    }
    return walk
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ successors: [[Int]], root: Int) throws -> String? {
    let report = try PostOrderClosure.Machine.ValidationScenario.run(
        "walk", configuration: .init(successors: successors, root: root),
        checking: Set(PostOrderClosure.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// The generated depth-first search the module closure runs enters, reads and finishes nodes exactly as
/// the recursive search did, stops at the same cycle, and keeps its invariants on every small graph.
struct PostOrderClosureModelTests {
    @Test("a run enters, reads and finishes nodes as the recursive search did, on every graph of up to four nodes from every root",
          arguments: 1...4)
    func walksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for root in 1...count {
                let reversed = graph.map { Array($0.reversed()) }
                #expect(try generatedWalk(graph, root: root) == handWrittenWalk(graph, root: root), "\(graph), root \(root)")
                #expect(try generatedWalk(reversed, root: root) == handWrittenWalk(reversed, root: root),
                        "\(reversed), root \(root)")
            }
        }
    }

    @Test("fixed cases: post-order, a repeated edge, a cycle behind a finished branch, a self-edge")
    func walksFixedCases() throws {
        #expect(try generatedWalk([[2, 3], [3], []], root: 1).order == [3, 2, 1])
        #expect(try generatedWalk([[2, 2], []], root: 1).edges == [1, 2])
        let cycle = try generatedWalk([[2, 3], [], [4], [3]], root: 1)
        #expect(cycle.order == [2])
        #expect(cycle.cycle == [3, 4, 3])
        #expect(try generatedWalk([[1]], root: 1).cycle == [1, 1])
    }

    @Test("runs agree with the recursive search on seeded random graphs, with repeated and unordered edges")
    func walksRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xDF5_0DE4)
        for round in 0..<300 {
            let count = Int.random(in: 1...40, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 3 != 0, using: &generator)
                .map { targets in (targets + targets.prefix(1)).shuffled(using: &generator) }
            let root = Int.random(in: 1...count, using: &generator)
            #expect(try generatedWalk(graph, root: root) == handWrittenWalk(graph, root: root), "\(graph), root \(root)")
        }
    }

    @Test("a check of every graph of up to three nodes from every root finds no violation and every run ends",
          arguments: 1...3)
    func checksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for root in 1...count {
                let defect = try violation(graph, root: root)
                #expect(defect == nil, "\(graph), root \(root): \(defect ?? "")")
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
        for configuration in [PostOrderClosure.Configuration(count: 1, offsets: [0, 1], targets: [2], root: 1),
                              PostOrderClosure.Configuration(count: 1, offsets: [0, 0], targets: [], root: 2),
                              PostOrderClosure.Configuration(count: 0, offsets: [0], targets: [], root: 0)] {
            let scenario = PostOrderClosure.Machine.ValidationScenario.run(
                "malformed", configuration: configuration, checking: Set(PostOrderClosure.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
