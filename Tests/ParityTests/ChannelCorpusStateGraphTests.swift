import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ChannelCorpusStateGraphTests {
    @Test("Channel pins each upstream wrapper and resolves its model-owned scenario")
    func pinsIndependentReferences() throws {
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
        let declarations = manifest.cases.filter { $0.sourceModel.rawValue == "channel" }
        #expect(Set(declarations.map(\.id)) == ["channel", "ap-channel", "ap-channel-composing", "ap-channel-fifo"])
        for declaration in declarations {
            #expect(try declaration.resolveScenario()?.name == declaration.scenario)
            let module = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/" + declaration.module))
            let configuration = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/" + declaration.configuration))
            #expect(SHA256.hex(module) == declaration.moduleSHA256)
            #expect(SHA256.hex(configuration) == declaration.cfgSHA256)
            if declaration.id != "channel" {
                #expect(declaration.imports == ["channel/Channel.tla"])
            }
        }
        let channel = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/channel/Channel.tla"))
        #expect(SHA256.hex(channel) == "8b2cbd4533a157ae0760e3117e3c008fb9a31dc3673005fc8b537d3879de1bfc")
    }

    @Test("Channel configurations retain complete graphs, invariants, deadlock checks, and formal value tags")
    func preservesConfiguredGraphs() throws {
        let scenarios = ChannelChecks.scenarios.map(\.request)
        #expect(scenarios.map(\.name) == ["Upstream", "APChannel", "MixedData"])
        for scenario in scenarios {
            let count = scenario.configuration.dataValues.count
            let run = try NativeScenarioRun(scenario, maximumStates: 100)
            try run.validateExpectations()
            #expect(run.coverage.coversCompleteScenario)
            let graph = try #require(run.native.graph).graph
            #expect(graph.initialStateKeys.count == 2 * count)
            #expect(graph.states.count == 4 * count)
            #expect(graph.edges.count == 2 * count * (count + 1))
            #expect(run.native.checks.deadlock == .satisfied)
            #expect(run.native.checks.properties == ["TypeInvariant": .satisfied])
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered.checksDeadlock)
            #expect(rendered.checkNames == ["TypeInvariant"])
            let expected: Set<Substring> = switch scenario.name {
            case "Upstream": ["d1", "d2", "d3"]
            case "APChannel": ["\"d1_OF_DATUM\"", "\"d2_OF_DATUM\""]
            default: ["d1", "\"d1_OF_DATUM\""]
            }
            let binding = try #require(rendered.tlaBundle.cfg.split(separator: "\n").first { $0.hasPrefix("CONSTANT Data = {") })
            try #require(binding.last == "}")
            let members = binding.dropFirst("CONSTANT Data = {".count).dropLast().split(separator: ", ")
            #expect(Set(members) == expected)
            #expect(count == expected.count)
        }
    }
}
