import PortTestScope
import PortRegistry
import UpstreamPorts
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

@Suite(.serialized, PublishedPortsScope()) struct ReachableGraphContractTests {
  @Test("DieHard canonical model has its declared reachable graph")
  func dieHardCanonicalGraph() throws {
    let graph = try ReachabilityGraph(initialMachines: DieHardModel.Machine.initialMachines(), maximumStates: 100)
    #expect(graph.transitions.count == 16)
  }

  @Test("Chameneos configured machine retains initial choices and upstream checks")
  func chameneosConfiguredInitialStatesAndChecks() throws {
    let scenario = ChameneosChecks.chameneos.request
    #expect(scenario.name == "Chameneos")
    let configuration = scenario.configuration
    let rendered = try renderCorpusValidation(scenario)
    #expect(rendered.checkNames == ["TypeOK", "SumMet"])
    #expect(!rendered.checksDeadlock)
    #expect(rendered.tlaBundle.cfg.contains("N = 4"))
    #expect(rendered.tlaBundle.cfg.contains("M = 4"))
    #expect(rendered.tlaBundle.cfg.contains("Faded = Faded"))
    #expect(rendered.tlaBundle.cfg.contains("MeetingPlaceEmpty = MeetingPlaceEmpty"))
    #expect(try scenario.initialMachines().count == 81)
    let started = try ChameneosModel.Machine.makeMachine(configuration: configuration).snapshot
    #expect(try scenario.initialMachines().contains { $0.snapshot == started })
    // A creature state is built only inside the ports module, so take the blue, red, yellow, blue colors from a starting state.
    let colors: [ChameneosModel.Color] = [.colored(.blue), .colored(.red), .colored(.yellow), .colored(.blue)]
    let start = try #require(try scenario.initialMachines().first { machine in
      (1...4).map { machine.state.chameneoses[$0].color } == colors
        && (1...4).allSatisfy { machine.state.chameneoses[$0].meetings == 0 }
    })
    let native = try ChameneosModel.Machine.makeMachine(.init(chameneoses: start.state.chameneoses,
      meetingPlace: .vacant, numMeetings: 0), configuration: configuration)
    #expect(try native.violatedInvariants(atLevel: 1).isEmpty)
    #expect(try native.enabledActions().count == 1)
    #expect(try native.successors().count == 4)
  }

  @Test("Chameneos native checking exhausts its configured state space")
  func chameneosNativeChecking() throws {
    let scenario = ChameneosChecks.chameneos.request
    let summary = try MachineValidator.run(
      initialMachines: scenario.initialMachines(), maximumStates: 50_000,
      checking: scenario.checking, stopOnViolation: false
    ) { _ in }
    if case .exhausted = summary.completion {} else { Issue.record("Exploration did not finish") }
    #expect(summary.initialStates == 81)
    #expect(summary.states == 34_534)
    #expect(summary.initialStates + summary.edges == 104_697)
    #expect(summary.violatedInvariants.isEmpty)
  }
}
