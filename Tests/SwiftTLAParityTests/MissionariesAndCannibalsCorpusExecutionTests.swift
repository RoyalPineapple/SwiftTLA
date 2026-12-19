import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct MissionariesAndCannibalsCorpusExecutionTests {
    @Test("both published configurations resolve to pinned independent inputs")
    func pinnedConfigurations() throws {
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
        let declarations = manifest.cases.filter { $0.sourceModel.rawValue == "missionaries-and-cannibals" }
        #expect(Set(declarations.map(\.scenario)) == ["MissionariesAndCannibals", "APMissionariesAndCannibals"])
        for declaration in declarations {
            #expect(try declaration.resolveScenario()?.name == declaration.scenario)
            let module = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/" + declaration.module))
            let configuration = try Data(contentsOf: projectURL(
                "Verification/FiniteGraph/fixtures/" + declaration.configuration))
            #expect(SHA256.hex(module) == declaration.moduleSHA256)
            #expect(SHA256.hex(configuration) == declaration.cfgSHA256)
            #expect(declaration.comparisonMode == .exhaustive)
        }
    }

    @Test("a crossing moves one or two people and leaves both banks safe")
    func crossingRelation() throws {
        for scenario in MissionariesAndCannibalsChecks.scenarios.map(\.request) {
            let initial = try #require(scenario.initialMachines().first)
            let people = scenario.configuration.missionaries.union(scenario.configuration.cannibals)
            #expect(initial.state.boat == .east)
            let initialEast = try #require(initial.state.people[.east])
            #expect(initialEast == people)
            #expect(initial.state.people[.west] == [])
            let sample = try #require(people.first)
            #expect(sample.tlaValue == (!scenario.name.hasPrefix("AP")
                ? .constant(sample.rawValue) : .string(sample.rawValue)))
            let successors = try initial.successors()
            #expect(!successors.isEmpty)
            for (_, successor) in successors {
                let east = try #require(successor.state.people[.east])
                let west = try #require(successor.state.people[.west])
                #expect(successor.state.boat == .west)
                #expect((1...2).contains(west.count))
                #expect(east.isDisjoint(with: west))
                #expect(east.union(west) == people)
                for bank in [east, west] {
                    let missionaries = bank.intersection(scenario.configuration.missionaries).count
                    let cannibals = bank.count - missionaries
                    #expect(missionaries == 0 || cannibals <= missionaries)
                }
            }
        }
    }

    @Test("the model selects the published deliberate solution violation")
    func solutionSelection() throws {
        let scenarios = MissionariesAndCannibalsChecks.scenarios.map(\.request)
        #expect(scenarios.map(\.name) == ["MissionariesAndCannibals", "APMissionariesAndCannibals", "Pair", "APPair"])
        for scenario in scenarios {
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered.checkNames == ["TypeOK", "Solution"])
            #expect(rendered.checksDeadlock)
            #expect(scenario.checkingMode == .exhaustive)
            if scenario.name.hasPrefix("AP") {
                #expect(rendered.tlaBundle.cfg.contains("\"m1_OF_PERSON\""))
                #expect(rendered.tlaBundle.cfg.contains("\"c1_OF_PERSON\""))
            } else {
                #expect(rendered.tlaBundle.cfg.contains("m1"))
                #expect(!rendered.tlaBundle.cfg.contains("\"m1_OF_PERSON\""))
            }
            let run = try NativeScenarioRun(scenario, maximumStates: 1_000)
            try run.validateExpectations()
            guard case .violated = run.native.checks.properties["Solution"] else {
                Issue.record("Expected the published solution counterexample")
                continue
            }
            #expect(run.coverage.coversCompleteScenario)
            let complete = try MachineValidator.run(initialMachines: scenario.initialMachines(),
                maximumStates: 1_000, checking: scenario.checking, stopOnViolation: false) { _ in }
            if case .exhausted = complete.completion {} else {
                Issue.record("Expected complete exploration after the solution witness")
            }
            #expect(complete.violatedInvariants.count == 1)
            #expect(complete.violatedInvariants.contains {
                scenario.formalPropertyNames[$0] == "Solution"
            })
            #expect(!complete.deadlockFound)
        }
    }
}
