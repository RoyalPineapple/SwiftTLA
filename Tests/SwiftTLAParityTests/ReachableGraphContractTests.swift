import PortTestScope
import UpstreamPorts
@testable import SwiftTLA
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
    let scenario = try #require(ChameneosModel.Machine.validationScenarios().first)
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
    #expect(throws: GeneratedMachineError.ambiguousInitialState) {
      try ChameneosModel.Machine.makeMachine(configuration: configuration)
    }
    let native = try ChameneosModel.Machine.makeMachine(.init(chameneoses: [
      1: .init(first: .first(.blue), second: 0), 2: .init(first: .first(.red), second: 0),
      3: .init(first: .first(.yellow), second: 0), 4: .init(first: .first(.blue), second: 0)
    ], meetingPlace: .second(.empty), numMeetings: 0), configuration: configuration)
    #expect(try native.violatedInvariants(atLevel: 1).isEmpty)
    #expect(try native.enabledActions().count == 1)
    #expect(try native.successors().count == 4)
  }

  @Test("Chameneos native checking exhausts its configured state space")
  func chameneosNativeChecking() throws {
    let scenario = try #require(ChameneosModel.Machine.validationScenarios().first)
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

  @Test("Multi-choose is Cartesian product")
  func multiChooseProduct() throws {
    let action = ActionExpr.existsAction("first", .setLiteral([.int(1), .int(2)]),
      .existsAction("second", .setLiteral([.int(10), .int(20)]),
        .and(.assign(.named("x"), .variable("first")), .assign(.named("y"), .variable("second")))))
    let states = try compiledActionProjections(action, from: [("x", .int(0)), ("y", .int(0))])
    let expected = try [
      projection([("x", .int(1)), ("y", .int(10))]), projection([("x", .int(1)), ("y", .int(20))]),
      projection([("x", .int(2)), ("y", .int(10))]), projection([("x", .int(2)), ("y", .int(20))])
    ]
    #expect(states.count == 4)
    #expect(Set(states) == Set(expected))
  }
}
