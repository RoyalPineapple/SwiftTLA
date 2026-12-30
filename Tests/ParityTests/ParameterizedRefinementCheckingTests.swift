import PortTestScope
import SwiftTLA
import Testing
import UpstreamParity

@Suite(PublishedPortsScope())
struct ParameterizedRefinementCheckingTests {
    @Test("configured refinement export binds the abstract module to its typed parameter")
    func exportsMappedAbstractParameters() throws {
        for (index, scenario) in try ParameterizedRefinementCounter.scenarios().enumerated() {
            let bundle = try renderCorpusValidation(scenario).tlaBundle
            let abstract = try #require(bundle.imports.first { $0.name == "ParameterizedAbstractCounter" })
            #expect(bundle.cfg.contains("CONSTANT limit = \(index + 1)"))
            #expect(abstract.tla.contains("CONSTANT Limit"))
            #expect(bundle.tla.contains("INSTANCE ParameterizedAbstractCounter WITH Limit <- limit + 1, abstractValue <- count"))
        }
    }

    @Test("native refinement checks each configured abstract limit")
    func checksMappedAbstractParameters() throws {
        for limit in 1...2 {
            let configuration = ParameterizedRefinementCounter.Configuration(limit: limit)
            let machines = try ParameterizedRefinementCounter.initialMachines(configuration: configuration)
            let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 10)
            #expect(graph.initialStates.map(\.count) == [limit + 1])
            #expect(graph.transitions.count == 2)
            #expect(graph.refinementFailures.isEmpty)
        }
    }

    @Test("both configured refinements keep the no-failure probe state-level and graph-free")
    func checksInitialFailureProbeForBothLimits() throws {
        for (index, scenario) in try ParameterizedRefinementCounter.scenarios().enumerated() {
            let rendered = try renderCorpusValidation(scenario)
            let probe = try #require(try rendered.initialEvaluationFailureBundle())
            let initName = probe.root.name + "__ProbeInit"
            let nextName = probe.root.name + "__ProbeNext"
            let stateName = probe.root.name + "__ProbeState"
            #expect(probe.tla.contains(#"\#(initName) == FALSE /\ Init /\ \#(stateName) = 0"#))
            #expect(probe.tla.contains("\(nextName) == FALSE /\\ \(stateName)' = \(stateName)"))
            #expect(probe.cfg.contains("CONSTANT limit = \(index + 1)"))
            #expect(probe.cfg.contains("INIT \(initName)"))
            #expect(probe.cfg.contains("NEXT \(nextName)"))
            #expect(probe.tla.contains(#"ASSUME PrintT(__SwiftTLAInitialFailureEvents) /\ ~__SwiftTLAAnyInitialEvaluationFailure"#))
            let plain = try #require(try rendered.initialEvaluationFailureBundle(capturingRecord: false))
            #expect(plain.cfg == probe.cfg)
            #expect(plain.tla.contains("ASSUME ~__SwiftTLAAnyInitialEvaluationFailure"))
        }
    }
}
