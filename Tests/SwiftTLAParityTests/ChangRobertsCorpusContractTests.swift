import PortTestScope
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite("Chang-Roberts corpus checking", PublishedPortsScope())
struct ChangRobertsCorpusContractTests {
    @Test("The selected ring configuration controls initial states and liveness checks")
    func configuredRings() throws {
        let scenarios = ChangRobertsChecks.scenarios
        #expect(scenarios.map(\.name) == ["MCChangRoberts", "APChangRoberts", "TwoNodes"])

        for scenario in scenarios {
            let run = try NativeScenarioRun(scenario, maximumStates: 500)
            try run.validateExpectations()
            guard case .exhausted(let result) = run.native else {
                Issue.record("Expected complete generated-machine exploration for \(scenario.name)")
                continue
            }
            #expect(result.graph.isComplete)
            #expect(result.graph.graph.initialStateKeys.count == (scenario.name == "TwoNodes" ? 4 : 8))
            #expect(result.graph.graph.edgeCount > 0)
            #expect(result.checks.deadlock == nil)
            #expect(result.checks.allSatisfied)
            let expectedChecks: Set<String> = scenario.name != "APChangRoberts"
                ? ["TypeOK", "Correctness", "Liveness"] : ["TypeOK", "Correctness"]
            #expect(Set(result.checks.properties.keys) == expectedChecks)
        }
    }
}
