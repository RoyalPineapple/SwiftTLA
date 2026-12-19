import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct SingleLaneBridgeCorpusStateGraphTests {
    @Test("cars one position from the bridge start in the waiting queue")
    func adjacentLanes() throws {
        let run = SingleLaneBridgeChecks.adjacentLanes.request
        let machine = try SingleLaneBridgeModel.Machine.makeMachine(configuration: run.configuration)
        #expect(machine.state.waiting == [.leftOne, .rightOne])
        #expect(try machine.isEnabled(.enterBridge))
    }

    @Test("published bridge configuration checks the complete native graph and selected properties")
    func publishedConfiguration() throws {
        let scenario = SingleLaneBridgeChecks.mc.request
        #expect(scenario.name == "MC")

        let run = try NativeScenarioRun(scenario, maximumStates: 5_000)
        try run.validateExpectations()
        let graphRun = try #require(run.native.graph)
        #expect(graphRun.isComplete)
        let graph = graphRun.graph
        #expect(graph.initialStateKeys.count == 1)
        #expect(graph.states.count == 3_605)
        #expect(run.native.checks.properties == [
            "Invariants": .satisfied,
            "CarsInBridgeExitBridge": .satisfied,
            "CarsEnterBridge": .satisfied,
        ])
        #expect(run.native.checks.deadlock == .satisfied)
    }
}
