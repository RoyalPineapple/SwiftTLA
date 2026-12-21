import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ConfiguredProcessTests {
    @Test("configured populations share generated types, transitions, and symbolic export")
    func variesPopulation() throws {
        let scenarios = try ConfiguredProcessMachine.scenarios()
        #expect(scenarios.count == 3)
        let modules = try scenarios.map { try compiledFixture(ConfiguredProcessMachine.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredProcesses.swift").render(validation: $0).tlaBundle.tla }
        #expect(Set(modules).count == 1)
        for scenario in scenarios {
            let population = scenario.configuration.nodes
            var machine = try #require(scenario.initialMachines().first)
            let visited = try #require(TLAStateProjection.Token(validating: "visited"))
            let start = try machine.formalProjection(of: machine.snapshot)
            #expect(start.value(for: visited) == .function(Dictionary(uniqueKeysWithValues: population.map { (.int($0), .bool(false)) })))
            let actions = try machine.enabledActions()
            for action in actions {
                try machine.step(action)
            }
            #expect(machine.state.selected == population)
            let finished = try machine.formalProjection(of: machine.snapshot)
            #expect(finished.value(for: visited) == .function(Dictionary(uniqueKeysWithValues: population.map { (.int($0), .bool(true)) })))
            #expect(try machine.enabledActions() == [.Terminating])
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.transitions.count == 1 << population.count)
            #expect(graph.deadlockedStates.isEmpty)
            #expect(graph.temporalResults[.AllVisited]?.status == (population.isEmpty ? .satisfied : .violated))
            guard case .reached(let completed) = graph.reachabilityResults[.Complete] else {
                Issue.record("Missing completed-population witness")
                continue
            }
            #expect(completed.state.selected == population)
            var replay = try #require(scenario.initialMachines().first)
            let completionTrace = try graph.trace(to: completed)
            #expect(completionTrace.first?.state == replay.snapshot)
            for step in completionTrace.dropFirst() {
                try replay.step(#require(step.action))
                #expect(replay.snapshot == step.state)
            }
            #expect(replay.snapshot == completed)
            if !population.isEmpty {
                let progress = try #require(graph.temporalResults[.AllVisited])
                #expect(progress.reason == .violatingFairLasso)
                let lasso = try #require(progress.witness)
                #expect(!lasso.cycle.isEmpty)
                #expect(lasso.cycle.first == lasso.cycle.last)
                #expect(lasso.cycle.allSatisfy { $0.state.selected != population })
            }
            let rendered = try renderCorpusValidation(scenario)
            let visits = rendered.actions.filter { $0.sourceName == "visit" }
            #expect(Set(visits.map(\.arguments)) == Set(population.map { [TLAValue.int($0)] }))
        }
    }

    @Test("weak fairness applies to every configured instance, not the action family")
    func weakFairness() throws {
        for scenario in try WeaklyFairConfiguredProcessMachine.scenarios() {
            try checkFairness(try #require(scenario.initialMachines().first),
                population: scenario.configuration.nodes.count, property: .AllVisited, strong: false)
            let tla = try renderCorpusValidation(scenario).tlaBundle.tla
            #expect(tla.contains("\\A"))
            #expect(tla.contains("(\\A member \\in nodes : WF_vars(visit(member)))"))
            let backend = try compiledFixture(WeaklyFairConfiguredProcessMachine.self,
                in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredProcesses.swift").render(validation: scenario)
            #expect(backend.tlaBundle.tla.contains("(\\A process \\in nodes : WF_<<selected, pc>>(visit(process)))"))
        }
    }

    @Test("strong fairness applies to every configured instance, including empty populations")
    func strongFairness() throws {
        for scenario in try StronglyFairConfiguredProcessMachine.scenarios() {
            try checkFairness(try #require(scenario.initialMachines().first),
                population: scenario.configuration.nodes.count, property: .AllVisited, strong: true)
            #expect(try renderCorpusValidation(scenario).tlaBundle.tla.contains("(\\A member \\in nodes : SF_vars(visit(member)))"))
            let backend = try compiledFixture(StronglyFairConfiguredProcessMachine.self,
                in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredProcesses.swift").render(validation: scenario)
            #expect(backend.tlaBundle.tla.contains("(\\A process \\in nodes : SF_<<selected, pc>>(visit(process)))"))
        }
    }

    private func checkFairness<M: StateMachine>(_ machine: M, population: Int, property: M.Property, strong: Bool) throws {
        let fairness = try machine.fairnessConditions()
        #expect(fairness.count == population)
        #expect(fairness.allSatisfy { $0.isStrong == strong })
        let actions = try machine.successors().map(\.action)
        for obligation in fairness {
            #expect(actions.filter(obligation.matches).count == 1)
        }
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 20)
        #expect(graph.deadlockedStates.isEmpty)
        #expect(graph.temporalResults[property]?.status == .satisfied)
        #expect(graph.transitions.count == 1 << population)
    }
}
