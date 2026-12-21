import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import SwiftTLA
import UpstreamParity

@Suite(PublishedPortsScope())
struct EWD840CorpusExecutionTests {
    @Test("the published EWD840 configurations retain their selected checks")
    func publishedConfigurations() throws {
        let scenarios = EWD840Checks.scenarios.map(\.request)
        let scenario = try #require(scenarios.first { $0.name == "EWD840" })
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.cfg.contains("N = 3"))
        #expect(rendered.checkNames == ["TypeOK", "TerminationDetection", "Inv", "Liveness", "TDSpec"])
        #expect(!rendered.checksDeadlock)

        let ap = try #require(scenarios.first { $0.name == "APEWD840" })
        #expect(ap.checking.properties == [.TypeOK, .TerminationDetection])
        let apRendered = try renderCorpusValidation(ap)
        #expect(apRendered.tlaBundle.cfg.contains("N = 3"))
        #expect(apRendered.checkNames == ["TypeOK", "TerminationDetection"])
        #expect(!apRendered.checksDeadlock)

        let json = try #require(scenarios.first { $0.name == "EWD840_json" })
        #expect(json.checking.properties == [.JsonInv])
        let jsonRendered = try renderCorpusValidation(json)
        #expect(jsonRendered.tlaBundle.cfg.contains("N = 4"))
        #expect(jsonRendered.checkNames == ["JsonInv"])
        #expect(!jsonRendered.checksDeadlock)
    }

    @Test("EWD840 preserves one System fairness obligation across native and TLA outputs")
    func systemActionFairness() throws {
        let configuration = EWD840Model.Machine.Configuration(nodeCount: 3)
        let machine = try #require(EWD840Model.Machine.initialMachines(configuration: configuration).first)
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 1)
        #expect(conditions[0].matches(.initiateProbe))
        #expect(conditions[0].matches(.passToken(i: 1)))
        #expect(!conditions[0].matches(.sendMessage(i: 1)))
        #expect(!conditions[0].matches(.deactivate(i: 1)))
        let rendered = try compiledFixture(EWD840Model.self, in: "../../Examples/Sources/UpstreamPorts/ewd840/EWD840.swift").render(configuration: configuration,
            linking: [compiledFixture(SyncTerminationDetectionModel.self, in: "../../Examples/Sources/UpstreamPorts/ewd840/SyncTerminationDetection.swift")])
        let obligations = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.contains("WF_") }
        #expect(obligations.count == 1)
        #expect(obligations[0].contains("InitiateProbe"))
        #expect(obligations[0].contains("PassToken"))
        #expect(obligations[0].contains("\\/"))
    }

    @Test("each configured EWD840 node can deactivate without changing the token or colors")
    func deactivationPreservesOtherState() throws {
        let configuration = EWD840Model.Machine.Configuration(nodeCount: 3)
        let initial = try EWD840Model.Machine.initialMachines(configuration: configuration)
        for machine in initial {
            for node in 0..<configuration.nodeCount {
                let action = EWD840Model.Machine.Action.deactivate(i: node)
                let active = try #require(machine.state.active[node] as Bool?)
                #expect(try machine.isEnabled(action) == active)
                guard active else { continue }
                var next = machine
                try next.send(action)
                #expect(next.state.active[node] == false)
                for other in 0..<configuration.nodeCount where other != node {
                    #expect(next.state.active[other] == machine.state.active[other])
                }
                #expect(next.state.color == machine.state.color)
                #expect(next.state.tpos == machine.state.tpos)
                #expect(next.state.tcolor == machine.state.tcolor)
            }
        }
    }

    @Test("EWD840 checks liveness and deadlocks on its complete three-node graph")
    func completeConfiguredNativeGraph() throws {
        let configuration = EWD840Model.Machine.Configuration(nodeCount: 3)
        let initial = try EWD840Model.Machine.initialMachines(configuration: configuration)
        #expect(initial.count == 192)
        let native = try ReachabilityGraph(initialMachines: initial, maximumStates: 1_000)
        #expect(native.transitions.count == 302)
        #expect(native.temporalResults[.Liveness]?.status == .satisfied)
        #expect(native.checking.properties.contains(.TDSpec))
        #expect(native.refinementFailures[.TDSpec] == nil)
        #expect(try compiledFixture(EWD840Model.self, in: "../../Examples/Sources/UpstreamPorts/ewd840/EWD840.swift").render(configuration: configuration,
            linking: [compiledFixture(SyncTerminationDetectionModel.self, in: "../../Examples/Sources/UpstreamPorts/ewd840/SyncTerminationDetection.swift")]).checkNames.contains("Liveness"))
        let sender = try #require(initial.first {
            $0.state.active[0] == true && $0.state.active[1] == false && $0.state.active[2] == false
        })
        let outgoing = try #require(native.transitions[sender.snapshot])
        let sends = outgoing.filter { $0.action == .sendMessage(i: 0) }
        #expect(sends.count == 2)
        #expect(sends.contains { $0.target.state.active[1] == true && $0.target.state.active[2] == false })
        #expect(sends.contains { $0.target.state.active[1] == false && $0.target.state.active[2] == true })
        #expect(sends.allSatisfy { $0.target.state.color[0] == .black })
        let terminals = Set(native.transitions.keys.filter { native.transitions[$0]?.isEmpty == true })
        #expect(!terminals.isEmpty)
        #expect(Set(native.safetyViolations.keys) == terminals)
        #expect(native.safetyViolations.values.allSatisfy { $0 == [.deadlock] })
    }

    @Test("EWD840's generated machine refines synchronous termination detection, including fairness")
    func synchronousTerminationRefinement() throws {
        let scenario = try #require(EWD840Checks.scenarios.map(\.request).first { $0.name == "EWD840" })
        let initial = try scenario.initialMachines()
        let machine = try #require(initial.first)
        var concrete = try ReachabilityGraph(initialMachines: initial, maximumStates: 1_000,
            checking: .init(properties: [], checkDeadlock: false))
        #expect(scenario.checking.properties.contains(.TDSpec))
        let abstractConfiguration = SyncTerminationDetectionModel.Machine.Configuration(nodeCount: 3)
        let abstract = try SyncTerminationDetectionModel.Machine.initialMachines(configuration: abstractConfiguration)
        let abstractStart = try #require(abstract.first)
        #expect(try abstractStart.fairnessConditions().count == 1)
        let failures = try machine.refinementFailures(in: &concrete,
            checking: scenario.checking.properties)
        #expect(failures[.TDSpec] == nil)
    }

    @Test("the direct EWD840 scenario completes every selected native check")
    func directScenarioCheckResults() throws {
        let scenario = try #require(EWD840Checks.scenarios.map(\.request).first { $0.name == "EWD840" })
        let run = try NativeScenarioRun(scenario, maximumStates: 1_000)
        try run.validateExpectations()
        let graph = try #require(run.native.graph)
        #expect(graph.isComplete)
        #expect(graph.graph.initialStateKeys.count == 192)
        #expect(graph.graph.states.count == 302)
        #expect(Set(run.native.checks.properties.keys)
            == Set(["TypeOK", "TerminationDetection", "Inv", "Liveness", "TDSpec"]))
        #expect(run.native.checks.properties.values.allSatisfy { $0 == .satisfied })
        #expect(run.native.checks.deadlock == nil)
    }

    @Test("the EWD840 wrappers complete their selected native checks")
    func wrapperScenarioCheckResults() throws {
        let configurations: [(name: String, properties: Set<String>, initialStates: Int)] = [
            ("APEWD840", ["TypeOK", "TerminationDetection"], 192),
            ("EWD840_json", ["JsonInv"], 1_024)
        ]
        let scenarios = EWD840Checks.scenarios.map(\.request)
        for configuration in configurations {
            let scenario = try #require(scenarios.first { $0.name == configuration.name })
            let run = try NativeScenarioRun(scenario, maximumStates: 100_000)
            try run.validateExpectations()
            let graph = try #require(run.native.graph)
            #expect(graph.isComplete)
            #expect(graph.graph.initialStateKeys.count == configuration.initialStates)
            #expect(Set(run.native.checks.properties.keys) == configuration.properties)
            #expect(run.native.checks.properties.values.allSatisfy { $0 == .satisfied })
            #expect(run.native.checks.deadlock == nil)
        }
    }

    @Test("the model-owned refinement exports the generated abstract module and check")
    func refinementExportsGeneratedAbstractModel() throws {
        let scenario = try #require(EWD840Checks.scenarios.map(\.request).first { $0.name == "EWD840" })
        let rendered = try renderCorpusValidation(scenario)
        let file = projectURL("Examples/Sources/UpstreamPorts/ewd840/SyncTerminationDetection.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty && result.models.count == 1)
        let abstract = try #require(result.models.first).exported()
        #expect(rendered.checkNames.contains("TDSpec"))
        #expect(rendered.tlaBundle.cfg.contains("PROPERTY TDSpec"))
        #expect(rendered.tlaBundle.imports.first { $0.name == "SyncTerminationDetectionModel" }?.tla == abstract.tla)
        #expect(rendered.tlaBundle.root.tla.contains(
            "TDSpec_target == INSTANCE SyncTerminationDetectionModel WITH N <- N, active <- active, terminationDetected <- terminationDetected"))
        #expect(rendered.tlaBundle.root.tla.contains("TDSpec == TDSpec_target!Spec"))
    }

    @Test("EWD840's configured domain supplies all four-node initial functions")
    func fourNodeInitialFunctions() throws {
        let configuration = EWD840Model.Machine.Configuration(nodeCount: 4)
        let initial = try EWD840Model.Machine.initialMachines(configuration: configuration)
        #expect(initial.count == 1_024)
        #expect(initial.allSatisfy {
            $0.state.active.count == 4 && $0.state.active.keys.contains(3)
                && $0.state.color.count == 4 && $0.state.color.keys.contains(3)
        })
    }
}
