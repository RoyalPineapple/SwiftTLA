import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct PrisonersCorpusStateGraphTests {
    @Test("the selected counter must belong to the participating prisoners")
    func counterMembership() throws {
        let configurations = [PrisonersModel.Configuration(prisoners: [.p3, .p4], designatedCounter: .p1),
                              PrisonersModel.Configuration(prisoners: [.p3, .p4], designatedCounter: .p4)]
        for configuration in configurations {
            let initial = try PrisonersModel.Machine.initialMachines(configuration: configuration)
            #expect(initial.count == 4)
            let expected = configuration.prisoners.contains(configuration.designatedCounter)
            for machine in initial {
                #expect(try machine.assumptionsHold() == expected)
            }
        }
    }

    @Test("the configured puzzle preserves four initial states, its complete graph, and every selected check")
    func configuredPuzzle() throws {
        let scenario = PrisonersChecks.prisoners.request
        #expect(scenario.name == "Prisoners")
        let run = try NativeScenarioRun(scenario, maximumStates: 1_000)
        try run.validateExpectations()
        #expect(run.coverage.coversCompleteScenario)
        let graph = try #require(run.native.graph).graph
        #expect(graph.initialStateKeys.count == 4)
        #expect(graph.states.count == 214)
        #expect(graph.edges.count == 856)
        #expect(run.native.checks.properties == [
            "TypeOK": .satisfied,
            "CountInvariant": .satisfied,
            "Safety": .satisfied,
            "Liveness": .satisfied
        ])
        #expect(run.native.checks.deadlock == .satisfied)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.tla.contains("(\\A prisoner \\in"))
        #expect(rendered.tlaBundle.tla.contains(": WF_"))
        #expect(rendered.checkNames == ["TypeOK", "CountInvariant", "Safety", "Liveness"])
    }

}
