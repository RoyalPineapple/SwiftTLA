import PortTestScope
import UpstreamPorts
import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ReadersWritersCorpusCheckingTests {
    @Test("a generated queue element retains its Swift request type and named record fields")
    func typedRequest() throws {
        let scenario = try #require(try ReadersWritersModel.Machine.validationScenarios().first)
        var machine = try #require(try scenario.initialMachines().first)
        let action = ReadersWritersModel.Action.enqueueReadRequest(actor: 1)
        #expect(try machine.formalCall(for: action) == FormalActionCall(name: "TryRead", arguments: [.int(1)]))
        try machine.send(action)
        let request: ReadersWritersModel.Request = try #require(machine.state.requestQueue.first)
        #expect(request.actor == 1 && request.kind == .read)
        #expect(request.tlaValue == .record(["kind": .string("read"), "actor": .int(1)]))
    }

    @Test("the same request queue satisfies the published safety and fair scenarios")
    func publishedScenarios() throws {
        let scenarios = try ReadersWritersModel.Machine.validationScenarios().filter { ["APReadersWriters", "MC"].contains($0.name) }
        #expect(scenarios.map(\.name) == ["APReadersWriters", "MC"])
        for scenario in scenarios {
            let run = try NativeScenarioRun(scenario, maximumStates: 25_000)
            try run.validateExpectations()
            let graph = try #require(run.native.graph)
            #expect(graph.isComplete)
            #expect(graph.graph.initialStateKeys.count == 1)
            #expect(graph.graph.states.count == 21_527)
            let expected = scenario.name == "MC" ? ["TypeOK", "Safety", "Liveness"] : ["Safety"]
            #expect(Set(run.native.checks.properties.keys) == Set(expected))
            #expect(run.native.checks.properties.values.allSatisfy { $0 == .satisfied })
            #expect(run.native.checks.deadlock == .satisfied)
        }
    }
}
