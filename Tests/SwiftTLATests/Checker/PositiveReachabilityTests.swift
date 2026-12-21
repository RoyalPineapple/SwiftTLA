import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct PositiveReachabilityTests {
    @Test("one native report keeps the selected invariant and the path to each positive goal")
    func reportSelectedGoals() throws {
        let counter = try ConfiguredCounter.Machine.makeMachine(configuration: .init(limit: 2, stopAtLimit: true))
        let report = try counter.checkReport(properties: [.Bounded, .AtLimit], checkDeadlock: false, maximumStates: 10)
        guard case .reached(let path, false?) = report.goals[.AtLimit] else {
            Issue.record("Expected an interior witness for AtLimit")
            return
        }
        #expect(path.map { $0.state.state.value } == [0, 1, 2])
        #expect(report.description.contains("Bounded  HELD"))
        #expect(report.description.contains("AtLimit  REACHED"))
        #expect(throws: ExplorationError.invalidStateLimit(0)) {
            try counter.checkReport(properties: [.AtLimit], checkDeadlock: false, maximumStates: 0)
        }
        for target in [0, 2, 3] {
            let start = try ReachabilityCounter.Machine.makeMachine(configuration: .init(target: target, exploredThrough: 1))
            let goal = try start.checkReport(properties: [.Target], checkDeadlock: false, maximumStates: 10)
            #expect(goal.description.contains([0: "at start", 2: "matched at constraint boundary", 3: "UNREACHABLE"][target]!))
        }
    }

    @Test("positive predicates and parameter bindings survive typed lowering")
    func retainsPositivePredicate() throws {
        let compilation = try syntaxSpecification(ReachabilityCounter.self, in: "ReachabilityFixtures.swift")
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let goal = try #require(program.behavior.reachabilityProperties.first)
        #expect(goal.name == "Target")
        #expect(goal.predicate.expression.operation == .equal)
        #expect(goal.predicate.expression.resultType == .bool)
        #expect(goal.predicate.expression.children.map(\.resultType) == [.int, .int])
        let target = try #require(program.layout.parameters.first { $0.reference.name == "target" })
        #expect(goal.predicate.expression.children.last?.operation == .boundValue(target.binder))
        #expect(compilation.description.reachabilityProperties == ["Target"])
        #expect(program.layout.stateProperties.map(\.declaration.kind) == [.invariant, .reachability])
    }

    @Test("native reachability retains full witnesses and does not truncate graph capture")
    func retainsNativeWitnesses() throws {
        for target in [0, 1, 2] {
            let graph = try ReachabilityGraph(initialMachines: ReachabilityCounter.Machine.initialMachines(
                configuration: .init(target: target, exploredThrough: 2)), maximumStates: 10)
            guard case .reached(let state) = graph.reachabilityResults[.Target] else {
                Issue.record("Expected a positive reachability witness for \(target)")
                continue
            }
            #expect(state.state.count == target)
            let trace = try graph.trace(to: state)
            #expect(trace.map { $0.state.state.count } == Array(0...target))
            var application = try ReachabilityCounter.Machine.makeMachine(
                configuration: .init(target: target, exploredThrough: 2))
            #expect(trace.first?.state == application.snapshot)
            for step in trace.dropFirst() {
                try application.send(#require(step.action))
                #expect(application.snapshot == step.state)
            }
            #expect(application.snapshot == state)
            #expect(graph.transitions.count == 3)
            #expect(graph.transitions.values.flatMap { $0 }.count == 2)
            #expect(graph.deadlockedStates.map { $0.state.count } == [2])
        }
    }

    @Test("only complete exploration establishes an unreachable goal")
    func unreachableAndIncompleteRemainDistinct() throws {
        let graph = try ReachabilityGraph(initialMachines: ReachabilityCounter.Machine.initialMachines(
            configuration: .init(target: 3, exploredThrough: 2)), maximumStates: 10)
        #expect(graph.reachabilityResults[.Target] == .unreachable)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.flatMap { $0 }.count == 2)
        for target in [0, 3] {
            #expect(throws: ExplorationError.stateLimitExceeded(1)) {
                try ReachabilityGraph(initialMachines: ReachabilityCounter.Machine.initialMachines(
                    configuration: .init(target: target, exploredThrough: 2)), maximumStates: 1)
            }
        }
    }

    @Test("constraint-boundary matches retain executable witness states outside the graph")
    func retainsBoundaryWitness() throws {
        let graph = try ReachabilityGraph(initialMachines: ReachabilityCounter.Machine.initialMachines(
            configuration: .init(target: 2, exploredThrough: 1)), maximumStates: 10)
        guard case .reached(let state) = graph.reachabilityResults[.Target] else {
            Issue.record("Expected a witness for the excluded candidate")
            return
        }
        #expect(graph.transitions[state] == nil)
        #expect(graph.transitions.count == 2)
        #expect(graph.deadlockedStates.isEmpty)
        #expect(try graph.trace(to: state).map { $0.state.state.count } == [0, 1, 2])
    }

    @Test("TLC export alone negates the predicate and retains positive check metadata")
    func negatesOnlyAtExport() throws {
        let scenarios = try ConfiguredCounter.scenarios()
        let first = try renderCorpusValidation(scenarios[0])
        let second = try renderCorpusValidation(scenarios[1])
        #expect(first.tlaBundle.tla == second.tlaBundle.tla)
        #expect(first.tlaBundle.cfg.contains("CONSTANT limit = 2"))
        #expect(second.tlaBundle.cfg.contains("CONSTANT limit = 4"))
        #expect(first.tlaBundle.tla.contains("AtLimit == value = limit"))
        let probe = first.violationOperator(for: "AtLimit")
        #expect(probe == "AtLimit_unreached")
        #expect(first.tlaBundle.tla.contains("\(probe) == ~AtLimit"))
        #expect(first.tlaBundle.cfg.contains("INVARIANT \(probe)\n"))
        #expect(first.reachabilityNames == ["AtLimit"])
        #expect(!first.invariantNames.contains("AtLimit"))
        let selected = try first.tlaBundle(checking: ["AtLimit"], checkDeadlock: false)
        #expect(selected.cfg.contains("INVARIANT \(probe)\n"))
        #expect(!selected.cfg.contains("INVARIANT Bounded"))
    }

    @Test("reachability declarations affect identity and reject conflicting property names")
    func declarationIdentityAndNames() throws {
        let original = try syntaxSource(ReachabilityCounter.self, in: "ReachabilityFixtures.swift")
        var changed = original
        changed.reachabilityProperties = [.init(name: "Target", body: .value(.bool(false)))]
        #expect(try original.compile().identity != changed.compile().identity)
        changed.reachabilityProperties = [.init(name: "Bounded", body: .value(.bool(true)))]
        #expect(throws: CompilationDiagnostic.self) { try changed.compile() }
    }

}
