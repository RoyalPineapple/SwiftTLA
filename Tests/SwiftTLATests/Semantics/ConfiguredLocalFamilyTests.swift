import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ConfiguredLocalFamilyTests {
    @Test("configured local families retain sparse and empty integer domains")
    func configuredDomains() throws {
        for scenario in try ConfiguredLocalFamilyModel.scenarios() {
            let members = scenario.configuration.members
            var machine = try #require(scenario.initialMachines().first)
            #expect(ConfiguredLocalFamilyModel.Machine.Property.allCases == [.Family])
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            for action in try machine.enabledActions() {
                try machine.send(action)
                #expect(try machine.violatedInvariants(atLevel: 1) == (members.isEmpty ? [] : [.Family]))
            }
            let graph = try scenario.explore(maximumStates: 10)
            #expect(graph.transitions.count == 1 << members.count)
            #expect(graph.safetyViolations.isEmpty == members.isEmpty)
            let rendered = try compiledFixture(ConfiguredLocalFamilyModel.self, in: "ConfiguredLocalFamilyFixtures.swift").render(validation: scenario)
            #expect(rendered.tlaBundle.tla.contains("DOMAIN value"))
        }
    }
}
