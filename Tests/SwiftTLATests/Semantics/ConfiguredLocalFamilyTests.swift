import Testing
@testable import SwiftTLA
import UpstreamParity

struct ConfiguredLocalFamilyTests {
    @Test("configured local families retain sparse and empty integer domains")
    func configuredDomains() throws {
        for scenario in try ConfiguredLocalFamilyModel.scenarios() {
            let members = scenario.configuration.members
            var machine = try #require(scenario.initialMachines().first)
            #expect(ConfiguredLocalFamilyModel.Machine.Property.allCases == [.Family])
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            for action in try machine.enabledActions() {
                try machine.step(action)
                #expect(try machine.violatedInvariants(atLevel: 1) == (members.isEmpty ? [] : [.Family]))
            }
            let graph = try scenario.explore(maximumStates: 10)
            #expect(graph.transitions.count == 1 << members.count)
            #expect(graph.safetyViolations.isEmpty == members.isEmpty)
            let rendered = try checkedScenario(scenario, in: "ConfiguredLocalFamilyFixtures.swift")
            #expect(rendered.invariantNames == ["Family"])
            #expect(rendered.tlaBundle.tla.contains("DOMAIN value = members"))
            #expect(rendered.tlaBundle.tla.contains(#"value = [member \in members |-> member + 10]"#))
        }
    }
}

extension ConfiguredLocalFamilyModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("empty", label: "Empty", configuration: .init(members: []), checking: properties),
            .init("one", label: "One", configuration: .init(members: [7]), checking: properties),
            .init("sparse", label: "Sparse", configuration: .init(members: [2, 5]), checking: properties)
        ]
    }
}
