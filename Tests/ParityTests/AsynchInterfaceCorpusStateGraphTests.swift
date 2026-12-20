import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct AsynchInterfaceCorpusStateGraphTests {
    @Test("AsynchInterface pins original and AP references with model-owned scenarios")
    func pinsIndependentReferences() throws {
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
        let declarations = manifest.cases.filter { $0.sourceModel.rawValue == "asynch-interface" }
        #expect(Set(declarations.map(\.id)) == ["asynch-interface", "ap-asynch-interface"])
        for declaration in declarations {
            #expect(try declaration.resolveScenario()?.name == declaration.scenario)
            let module = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/" + declaration.module))
            let configuration = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/" + declaration.configuration))
            #expect(SHA256.hex(module) == declaration.moduleSHA256)
            #expect(SHA256.hex(configuration) == declaration.cfgSHA256)
            if declaration.id == "ap-asynch-interface" {
                #expect(declaration.imports == ["asynch-interface/AsynchInterface.tla"])
            }
        }
        let original = try Data(contentsOf: projectURL("Verification/FiniteGraph/fixtures/asynch-interface/AsynchInterface.tla"))
        #expect(SHA256.hex(original) == "86adf068c65219ebe140e047dece85a9d04b9492d508e4aa4d5f86685ada09d4")
    }

    @Test("AsynchInterface preserves complete configured graphs, invariants, deadlocks, and formal tags")
    func preservesConfiguredGraphs() throws {
        let scenarios = AsynchInterfaceChecks.scenarios.map(\.request)
        #expect(scenarios.map(\.name) == ["Upstream", "APAsynchInterface", "MixedData"])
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
            #expect(!rendered.tlaBundle.tla.contains("Terminating =="))
            #expect(rendered.tlaBundle.tla.contains("\\in Data"))
            let expected: Set<Substring> = switch scenario.name {
            case "Upstream": ["d1", "d2", "d3"]
            case "APAsynchInterface": ["\"d1_OF_DATUM\"", "\"d2_OF_DATUM\""]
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
