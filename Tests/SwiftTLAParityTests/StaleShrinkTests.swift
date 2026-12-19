import SwiftTLA
import PortTestScope
import PortRegistry
import Testing
import UpstreamPorts
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct StaleShrinkTests {
    @Test("The two patient waits exhaust the graphs published in the upstream manifest",
          arguments: [(StaleShrinkChecks.patient.request, 16_848), (StaleShrinkChecks.patientWait.request, 43_348)])
    @MainActor
    func patient(_ scenario: CheckRequest<StaleShrink.Machine>, _ count: Int) throws {
        let run = try NativeScenarioRun(scenario, maximumStates: 50_000)
        try run.validateExpectations()
        #expect(run.native.graph?.graph.states.count == count)
    }

    @Test("One tick of delay lets every node act on a view from before the announcements")
    func shortDelay() throws {
        var machine = try #require(StaleShrinkChecks.tooShort.request.initialMachines().first)
        for node in 1...4 { try machine.send(.announce(node: node)) }
        try machine.send(.advanceTime)
        #expect(try machine.successors(for: .advanceTime).isEmpty)
        for node in 1...4 {
            machine = try #require(machine.successors(for: .recheck(node: node)).first {
                !$0.state.holds.contains(node)
            })
        }
        #expect(machine.state.holds.isEmpty)
    }

    @Test("The staggered announcements defeat the lower-ID rule even with four ticks of delay")
    func cascade() throws {
        var machine = try #require(StaleShrinkChecks.cascade.request.initialMachines().first)
        for node in (1...4).reversed() {
            try machine.send(.announce(node: node))
            try machine.send(.advanceTime)
        }
        for node in (1...4).reversed() {
            machine = try #require(machine.successors(for: .recheck(node: node)).first {
                !$0.state.holds.contains(node)
            })
            try machine.send(.advanceTime)
        }
        #expect(machine.state.holds.isEmpty)
    }
}
