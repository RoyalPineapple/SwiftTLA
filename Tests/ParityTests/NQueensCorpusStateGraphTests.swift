import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct NQueensCorpusStateGraphTests {
    @Test("The retained TLC NoSolutions counterexample belongs to the complete native graph")
    func decodesTLCCollectionCounterexample() throws {
        let scenario = NQueensChecks.fourQueens.request
        let native = try scenario.explore(maximumStates: 5_000)
        let graph = try CanonicalGraph(native)
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/FiniteGraph/TLCTrace/nqueens-nosolutions.json")
        let trace = try TLCTraceParser().parseCounterexample(Data(contentsOf: fixture), states: graph.states.values)
        #expect(trace.steps.count == 5)
        #expect(trace.cycleStartIndex == nil)
        try trace.validate(in: graph)
        let final = try #require(trace.steps.last)
        let state = try #require(graph.states[final.state])
        #expect(state.bindings["sols"] == .set([.tuple([.integer(2), .integer(4), .integer(1), .integer(3)])]))
    }

    @Test("FourQueens preserves its complete graph, generated transitions, and selected properties")
    func completeConfiguredGraph() throws {
        let scenario = NQueensChecks.fourQueens.request
        let machine = try NQueensModel(configuredWith: scenario.configuration)
        let native = try scenario.explore(maximumStates: 5_000)
        #expect(!native.safetyViolations.isEmpty)
        for (snapshot, violations) in native.safetyViolations {
            #expect(violations == [.invariant(.NoSolutions)])
            #expect(!snapshot.solutions.isEmpty)
        }
        #expect(native.temporalResults[.Termination]?.status == .satisfied)
        let exported = try CanonicalGraph(native)
        #expect(exported.states.count == 786)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.checkNames == ["Invariant", "TypeInvariant", "NoSolutions", "Termination"])
        #expect(rendered.checksDeadlock)
        #expect(rendered.tlaBundle.cfg.contains("CONSTANT N = 4"))
        struct Edge: Hashable {
            let source: NQueensModel
            let action: NQueensModel.Action
            let target: NQueensModel
        }
        let checkedEdges = Set(native.transitions.flatMap { source, transitions in
            transitions.map { Edge(source: source, action: $0.action, target: $0.target) }
        })
        var pending = try scenario.initialMachines()
        var states: Set<NQueensModel> = []
        var edges: Set<Edge> = []
        var ambiguous = 0
        while let current = pending.popLast() {
            guard states.insert(current.snapshot).inserted else { continue }
            try #require(states.count <= 786)
            for action in try current.enabledActions() {
                let successors = try current.successors(for: action)
                try #require(!successors.isEmpty)
                var sent = current
                try sent.step(action)
                var checked = current
                if successors.count == 1 {
                    #expect(sent == successors[0])
                    #expect(sent.snapshot == successors[0].snapshot)
                    try checked._step(action)
                    #expect(checked.snapshot == sent.snapshot)
                } else {
                    #expect(successors.contains { $0.snapshot == sent.snapshot })
                    ambiguous += 1
                    #expect(throws: GeneratedMachineError.ambiguousAction) { try checked._step(action) }
                    #expect(checked.snapshot == current.snapshot)
                }
                edges.formUnion(successors.map { Edge(source: current.snapshot, action: action, target: $0.snapshot) })
                pending.append(contentsOf: successors)
            }
        }
        #expect(states == Set(native.transitions.keys))
        #expect(edges == checkedEdges)
        #expect(ambiguous == 769)
        let terminalEdges = try native.transitions.flatMap { source, transitions in
            try transitions.filter { try machine.formalCall(for: $0.action).name == "Terminating" }.map { (source: source, target: $0.target) }
        }
        #expect(terminalEdges.count == 1)
        let edge = try #require(terminalEdges.first)
        #expect(edge.source == edge.target)
        let terminal = edge.source
        guard case .eventually(let isDone) = try machine.temporalProperties()[.Termination] else {
            Issue.record("Expected the generated termination predicate")
            return
        }
        #expect(try Set(native.transitions.keys.filter { try isDone($0, $0) }) == [terminal])
        #expect(terminal.pending.isEmpty)
        #expect(terminal.solutions == [[2, 4, 1, 3], [3, 1, 4, 2]])
    }

    @Test("FourQueens stops at NoSolutions without claiming its unevaluated properties passed")
    func noSolutionsProducesCounterexample() throws {
        let scenario = NQueensChecks.fourQueens.request
        let full = try NativeScenarioRun(scenario, maximumStates: 5_000)
        try full.validateExpectations()
        guard case .exhausted(let exhaustive) = full.native else {
            Issue.record("The exhaustive temporal comparison requires the complete graph")
            return
        }
        let decisive = CheckRequest<NQueensModel>(scenario.name, configuration: scenario.configuration,
            checking: scenario.checking.properties, expectingViolations: [.NoSolutions],
            deadlock: scenario.deadlockExpectation, checkingMode: .decisiveCounterexample, behavior: scenario.behavior)
        let run = try NativeScenarioRun(decisive, rendered: exhaustive.rendered, maximumStates: 5_000)
        try run.validateExpectations()
        guard case .violated(let trace) = run.native.checks.properties["NoSolutions"] else {
            Issue.record("Expected the NoSolutions counterexample")
            return
        }
        try trace.validate(in: exhaustive.graph.graph)
        let terminal = try #require(trace.steps.last)
        let state = try #require(exhaustive.graph.graph.states[terminal.state])
        guard case .orderedSet(let solutions) = state.bindings["sols"] else {
            Issue.record("Expected a set of discovered solutions")
            return
        }
        #expect(!solutions.isEmpty)
        #expect(run.native.graph == nil)
        #expect(run.native.checks.properties.filter { $0.key != "NoSolutions" }.values.allSatisfy { $0 == .unavailable })
        #expect(run.native.checks.deadlock == .unavailable)
        #expect(exhaustive.checks.properties.filter { $0.key != "NoSolutions" }.values.allSatisfy { $0 == .satisfied })
        #expect(exhaustive.checks.deadlock == .satisfied)
    }
}
