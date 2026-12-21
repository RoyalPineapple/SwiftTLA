import UpstreamParity
import SwiftTLACompilerSupport
import Testing
import Foundation
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ProcessFairnessExemptionTests {
    private let fixture = "ProcessFairnessExemptionFixtures.swift"

    @Test("An external input cannot discharge the weak fairness of a single process")
    func soloProgress() throws {
        let machine = try SoloWorker.Machine.makeMachine()
        let conditions = try machine.fairnessConditions()
        try #require(conditions.count == 1)
        #expect(!conditions[0].isStrong)
        #expect(conditions[0].matches(.finish))
        #expect(!conditions[0].matches(.post))
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10)
        #expect(graph.temporalResults[.finishes]?.status == .satisfied)
        let model = try CheckedTurn(machine: SoloWorker.Machine.self, in: fixture)
        let obligations = model.bundle.tla.split(separator: "\n").filter { $0.contains("WF_") }
        try #require(obligations.count == 1)
        #expect(obligations[0].contains("finish"))
        #expect(!obligations[0].contains("(Next)"))
    }

    @Test("A strong process can wait forever at an exempt step")
    func strongExemption() throws {
        let machine = try StrongWorker.Machine.makeMachine()
        let conditions = try machine.fairnessConditions()
        try #require(conditions.count == 1)
        #expect(conditions[0].isStrong)
        #expect(conditions[0].matches(.finish))
        #expect(!conditions[0].matches(.waitForInput))
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10)
        #expect(graph.temporalResults[.finishes]?.status == .violated)
        let model = try CheckedTurn(machine: StrongWorker.Machine.self, in: fixture)
        let obligations = model.bundle.tla.split(separator: "\n").filter { $0.contains("SF_") }
        try #require(obligations.count == 1)
        #expect(obligations[0].contains("finish"))
        #expect(!obligations[0].contains("waitForInput"))
    }

    @Test("an outstanding request can stutter forever unless its grant is weakly fair")
    func reportWaitingLock() throws {
        let scenarios = try WaitingLockModel.scenarios()
        let fair = try #require(scenarios.first { $0.name == "weakGrant" }).checkReport(maximumStates: 10)
        let empty = try #require(scenarios.first { $0.name == "noFairness" }).checkReport(maximumStates: 10)
        guard case .exhausted(let fairGraph) = fair.outcome, case .exhausted(let emptyGraph) = empty.outcome else {
            Issue.record("Expected complete graphs for both configurations")
            return
        }
        #expect(fairGraph.initialStates == emptyGraph.initialStates)
        #expect(fairGraph.transitions.keys == emptyGraph.transitions.keys)
        for (state, edges) in fairGraph.transitions {
            #expect(emptyGraph.transitions[state]?.map(\.action) == edges.map(\.action))
            #expect(emptyGraph.transitions[state]?.map(\.target) == edges.map(\.target))
        }
        #expect(fairGraph.behavior == emptyGraph.behavior)
        #expect(fair.checking.properties == empty.checking.properties)
        #expect(fair.context.scenario?.selectedFairnessProfile == nil)
        #expect(empty.context.scenario?.selectedFairnessProfile == "noGrantAssumption")
        #expect(fair.context.suppliedFairness?.map(\.isStrong) == [false])
        #expect(empty.context.suppliedFairness?.isEmpty == true)
        #expect(fair.effectiveFairness?.map(\.isStrong) == [false])
        #expect(empty.effectiveFairness?.isEmpty == true)
        #expect(fairGraph.temporalResults[.eventuallyOwns]?.status == .satisfied)
        let violation = try #require(emptyGraph.temporalResults[.eventuallyOwns])
        #expect(violation.status == .violated)
        let lasso = try #require(violation.witness)
        #expect(lasso.cycle.first == lasso.cycle.last)
        #expect(lasso.cycle.allSatisfy { !$0.state.bobOwns })
        #expect(!lasso.cycleActions.isEmpty && lasso.cycleActions.allSatisfy { $0 == nil })
        #expect(empty.description.contains("Checked fair cycle"))
        #expect(empty.description.contains("unchanged (implicit stutter)"))
    }

    @Test("a validation scenario can select a narrower fairness obligation without changing actions")
    func scenarioFairnessSelection() throws {
        let scenarios = try ScenarioFairnessSelectionModel.scenarios()
        #expect(scenarios.map(\.name) == ["strict", "relaxed", "noFairness"])
        let strictReport = try scenarios[0].checkReport(maximumStates: 10)
        let relaxedReport = try scenarios[1].checkReport(maximumStates: 10)
        guard case .exhausted(let strict) = strictReport.outcome,
              case .exhausted(let relaxed) = relaxedReport.outcome else {
            Issue.record("Expected both scenarios to exhaust")
            return
        }
        for (scenario, report) in zip(scenarios, [strictReport, relaxedReport]) {
            let start = try #require(scenario.initialMachines().first)
            let scopes = try scenario.fairnessConditions(on: start)
            #expect(report.effectiveFairness?.map(\.name) == scopes.map(\.name))
            #expect(report.effectiveFairness?.map(\.isStrong) == scopes.map(\.isStrong))
            #expect(report.effectiveFairness?.map(\.usesProjection) == scopes.map { $0.changes != nil })
        }
        #expect(strictReport.description.contains("SATISFIED"))
        #expect(relaxedReport.description.contains("Checked fair cycle"))
        #expect(relaxedReport.description.contains("unchanged (implicit stutter)"))
        let limited = try scenarios[0].checkReport(maximumStates: 1)
        #expect(limited.description.contains("UNDETERMINED"))
        #expect(strict.temporalResults[.Entered]?.status == .satisfied)
        #expect(relaxed.temporalResults[.Entered]?.status == .violated)
        struct Edge: Hashable {
            let source: ScenarioFairnessSelectionModel.Machine.Snapshot
            let action: ScenarioFairnessSelectionModel.Action
            let target: ScenarioFairnessSelectionModel.Machine.Snapshot
        }
        func edges(_ graph: ReachabilityGraph<ScenarioFairnessSelectionModel.Machine>) -> Set<Edge> {
            Set(graph.transitions.flatMap { source, outgoing in
                outgoing.map { Edge(source: source, action: $0.action, target: $0.target) }
            })
        }
        #expect(strict.initialStates == relaxed.initialStates)
        #expect(edges(strict) == edges(relaxed))
        let strictRender = try checkedScenario(scenarios[0], in: fixture)
        let relaxedRender = try checkedScenario(scenarios[1], in: fixture)
        #expect(strictRender.tlaBundle.tla == relaxedRender.tlaBundle.tla)
        #expect(strictRender.tlaBundle.cfg.contains("SPECIFICATION Spec\n"))
        #expect(relaxedRender.tlaBundle.cfg.contains("SPECIFICATION mayWait\n"))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(ScenarioFairnessSelectionModel.self, in: fixture)))
        let profile = try #require(program.behavior.fairnessProfiles.first)
        #expect(profile.name == "mayWait")
        let module = strictRender.tlaBundle.tla
        #expect(module.contains("vars == <<entered, position>>\n"))
        for (name, steps) in [("Spec", #"ncs(member) \/ cs(member)"#), (profile.name, "cs(member)")] {
            let rule = "\(name) == Init /\\ [][Next]_vars /\\ (\\A member \\in {0} : WF_vars(\(steps)))\n"
            #expect(module.components(separatedBy: rule).count == 2)
        }

        // After entering once, the process alternates between the same two positions.
        let machine = try #require(try scenarios[0].initialMachines().first)
        let promise = try #require(try machine.fairnessConditions().first)
        let entry = try #require(try machine.successors().first)
        let cycle = try #require(try entry.machine.successors().first).machine
        let first = try #require(try cycle.successors().first)
        let second = try #require(try first.machine.successors().first)
        #expect(first.action != second.action)
        #expect(promise.matches(first.action) && promise.matches(second.action))
        #expect(second.machine.snapshot == cycle.snapshot)
    }

    @Test("A profile omitting all process turns removes the obligation without removing edges")
    func omitsAllProcessTurnFairness() throws {
        typealias Machine = ScenarioFairnessSelectionModel.Machine
        let active = try Machine.makeMachine()
        let run = try #require(try ScenarioFairnessSelectionModel.scenarios().first { $0.name == "noFairness" })
        let start = try #require(try run.initialMachines().first)
        #expect(start.snapshot == active.snapshot)
        #expect(try run.fairnessConditions(on: start).isEmpty)
        let actual = try start.successors()
        let expected = try active.successors()
        #expect(actual.map(\.action) == expected.map(\.action))
        #expect(actual.map { $0.machine.snapshot } == expected.map { $0.machine.snapshot })
        let strict = try #require(try ScenarioFairnessSelectionModel.scenarios().first { $0.name == "strict" })
        let unfiltered = try checkedScenario(strict, in: fixture)
        let filtered = try checkedScenario(run, in: fixture)
        #expect(filtered.actions == unfiltered.actions)
        #expect(filtered.tlaBundle.root.tla == unfiltered.tlaBundle.root.tla)
        #expect(filtered.tlaBundle.cfg.contains("SPECIFICATION noTurns\n"))
        let rules = filtered.tlaBundle.tla.split(separator: "\n").filter { $0.hasPrefix("noTurns == ") }
        #expect(rules == ["noTurns == Init /\\ [][Next]_vars"])
        #expect(!rules.contains { $0.contains("WF_") || $0.contains("SF_") })
    }

    @Test("process fairness is one obligation over all eligible atomic steps")
    func groupedProcessFairness() throws {
        let machine = try ProcessFairnessGroupModel.Machine.makeMachine()
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 1)
        let first = try #require(machine.successors().first)
        let second = try #require(first.machine.successors().first)
        #expect(conditions[0].matches(first.action))
        #expect(conditions[0].matches(second.action))
        let rendered = try CheckedTurn(machine: ProcessFairnessGroupModel.Machine.self, in: fixture)
        let obligations = rendered.bundle.tla.split(separator: "\n").filter { $0.contains("WF_") }
        try #require(obligations.count == 1)
        #expect(obligations[0].contains("WF_vars(first(member) \\/ second(member))"))
        #expect(obligations[0].contains("first"))
        #expect(obligations[0].contains("second"))
        #expect(obligations[0].contains("\\/"))
    }

    @Test("an exempt entry step permits a generated-machine stuttering counterexample")
    func exemptEntry() throws {
        let machine = try ProcessFairnessExemptionModel.Machine.makeMachine()
        let native = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10,
            checking: .init(properties: [.Entered], checkDeadlock: false))
        #expect(native.transitions.count == 4)
        let result = try #require(native.temporalResults[.Entered])
        #expect(result.status == .violated)
        let witness = try #require(result.witness)
        #expect(witness.cycle == [machine.snapshot, machine.snapshot])
        #expect(witness.cycleActions == [nil])
        #expect(try machine.fairnessConditions().count == 1)
        let rendered = try CheckedTurn(machine: ProcessFairnessExemptionModel.Machine.self, in: fixture)
        #expect(rendered.bundle.tla.contains("vars == <<entered, position>>"))
        let fairness = rendered.bundle.tla.split(separator: "\n").filter { $0.contains("WF_") }.joined()
        #expect(fairness.contains("WF_vars(cs(member))"))
        #expect(fairness.contains("cs(member)"))
        #expect(!fairness.contains("ncs("))
    }
}
