import Foundation
@testable import SwiftTLA
import SwiftTLANativeCompiler
import Testing
import UpstreamParity

/// The pinned TLC, run on the exported models of the compile-time algorithms, finds the states the
/// committed generated machines find.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct CompileTimeAlgorithmTLCTests {
    /// Dependencies in the models' numbering: an order with a tie-break, and a cycle behind a ready declaration.
    static let orderings: [[[Int]]] = [[[3], [], [2], [1, 2]], [[], [3, 4], [2], [3]]]
    /// A graph with a cycle, a tail and a repeated edge, and the seeds of each search.
    static let closures: [(successors: [[Int]], seeds: [Int])] = [
        ([[2], [3, 3], [1], [1]], [1]),
        ([[2], [3, 3], [1], [1]], [4, 4]),
        ([[], [1], [2]], [])
    ]
    /// Initialization plans over three variables, two of them declared: one certified, one that breaks
    /// the tie-break, and one that reads a variable before it is initialized.
    static let certificates: [[(variable: Int, reads: [Int], complete: Bool, independent: Bool)]] = [
        [(2, [], false, false), (1, [2], false, true)],
        [(2, [], false, true), (1, [], false, true)],
        [(1, [2], false, true), (2, [], false, true)]
    ]
    /// DAGs with shared children, a revisit from a second root, and a node with no code.
    static let numberings: [(code: [Int], children: [[Int]], roots: [Int])] = [
        ([1, 1, 1, 2], [[2, 3], [4, 4], [4, 4], []], [1, 2]),
        ([1, 0, 2], [[2, 3], [3], []], [1, 3])
    ]

    private static func source(_ name: String) -> URL {
        packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/\(name).swift")
    }

    @Test("TLC and generated dependency ordering agree on the complete labeled graph and selected outcomes",
          .enabled(if: pinnedTLCIsInstalled), arguments: orderings.indices)
    func tlcFindsTheOrderingStates(index: Int) throws {
        let scenario = DependencyOrder.Machine.ValidationScenario.run(
            "Order\(index)", configuration: .init(dependencies: Self.orderings[index]),
            checking: Set(DependencyOrder.Machine.Property.allCases))
        let maximumStates = 100_000
        let graph = try scenario.explore(maximumStates: maximumStates)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("DependencyOrder"), declarationNamed: "DependencyOrder")
            .render(validation: scenario)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (nativeReport, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario,
            caseID: "dependency-order-\(index)", rendered: rendered, maximumStates: maximumStates, in: directory)
        #expect(nativeReport.states == graph.transitions.count)
    }

    @Test("TLC checks the exported breadth-first search with no goal, as the closures run it, and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: closures.indices)
    func tlcFindsTheClosureStates(index: Int) throws {
        let closure = Self.closures[index]
        let scenario = ShortestTraceSearch.Machine.ValidationScenario.run(
            "Closure\(index)", configuration: .init(successors: closure.successors, initial: closure.seeds),
            checking: Set(ShortestTraceSearch.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("ShortestTraceSearch"), declarationNamed: "ShortestTraceSearch")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "reachable-set-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }

    /// Depth-first searches: one root with a cycle behind a finished branch, every node as a root in order.
    static let walks: [(successors: [[Int]], roots: [Int])] = [
        ([[2, 3], [], [4], [3]], [1]),
        ([[3], [], [2], [1, 2]], [1, 2, 3, 4])
    ]

    @Test("TLC checks the exported depth-first search and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: walks.indices)
    func tlcFindsTheDepthFirstStates(index: Int) throws {
        let walk = Self.walks[index]
        let scenario = PostOrderClosure.Machine.ValidationScenario.run(
            "Walk\(index)", configuration: .init(successors: walk.successors, roots: walk.roots),
            checking: Set(PostOrderClosure.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("PostOrderClosure"), declarationNamed: "PostOrderClosure")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "post-order-closure-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }

    /// Symbol folds: an instance clash through nested namespaces, and a fold with no clash.
    static let folds: [[FormalModuleClosure.SymbolScope]] = [
        [.init(locals: ["x"], relationships: []), .init(locals: [], relationships: [(1, "b")]),
         .init(locals: [], relationships: [(2, "a"), (1, "a!b")])],
        [.init(locals: ["x", "y"], relationships: []), .init(locals: ["x"], relationships: [(1, "a")])]
    ]

    @Test("TLC checks the exported symbol fold and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: folds.indices)
    func tlcFindsTheSymbolFoldStates(index: Int) throws {
        let scenario = VisibleSymbols.Machine.ValidationScenario.run(
            "Fold\(index)", configuration: FormalModuleClosure.symbolConfiguration(Self.folds[index]).configuration,
            checking: Set(VisibleSymbols.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("VisibleSymbols"), declarationNamed: "VisibleSymbols")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "visible-symbols-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }

    @Test("TLC checks the exported certificate model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: certificates.indices)
    func tlcFindsTheCertificateStates(index: Int) throws {
        let scenario = InitializationCertificate.Machine.ValidationScenario.run(
            "Certificate\(index)", configuration: .init(count: 3, declared: 2, entries: Self.certificates[index]),
            checking: Set(InitializationCertificate.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("InitializationCertificate"),
                                         declarationNamed: "InitializationCertificate").render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "initialization-certificate-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }

    @Test("TLC checks the exported value-numbering model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: numberings.indices)
    func tlcFindsTheNumberingStates(index: Int) throws {
        let dag = Self.numberings[index]
        let scenario = ValueNumbering.Machine.ValidationScenario.run(
            "Numbering\(index)", configuration: .init(code: dag.code, children: dag.children, roots: dag.roots),
            checking: Set(ValueNumbering.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("ValueNumbering"), declarationNamed: "ValueNumbering")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "value-numbering-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
