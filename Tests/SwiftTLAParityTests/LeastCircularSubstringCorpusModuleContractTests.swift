import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite("Least Circular Substring corpus module contract", PublishedPortsScope())
struct LeastCircularSubstringCorpusModuleContractTests {
  @Test("keeps the upstream input domain and uses linked typed rotation in Correctness")
  func emitsModuleBundle() throws {
    let scenarios = LeastCircularSubstringChecks.scenarios.map(\.request)
    let scenario = try #require(scenarios.first)
    let bundle = try renderCorpusValidation(scenario).tlaBundle
    guard let config = bundle.root.cfg else {
      Issue.record("The root module needs a TLC configuration.")
      return
    }

    #expect(Set(bundle.imports.map(\.name)) == ["ZSequences", "ZeroBasedSequenceOperators"])
    #expect(bundle.root.tla.contains("EXTENDS Integers, FiniteSets, Sequences, ZSequences"))
    #expect(bundle.root.tla.contains("ZSequencesNat == 0..MaxStringLength"))
    // The local bounded operator can be renamed to avoid the import's ZSeq.
    let lines = bundle.root.tla.split(separator: "\n")
    let bounded = try #require(lines.first { $0.hasPrefix("ZSeq") && $0.contains("(elements) == UNION {") })
    let name = try #require(bounded.split(separator: "(").first)
    #expect(bounded.contains("\\in 0..MaxStringLength}"))
    let membership = "b \\in \(name)("
    let initial = try #require(lines.firstIndex(of: "Init =="))
    #expect(lines[initial...].dropFirst().prefix(while: { $0.hasPrefix("  ") }).contains { $0.contains(membership) && $0.contains("CharSetSize") })
    // The port tests the input key by key, so the type invariant no longer names the whole input domain.
    #expect(lines.contains { $0.hasPrefix("TypeInvariant ==") })
    #expect(config.contains("CONSTANT Nat <- [ZSequences]ZSequencesNat"))
    #expect(config.contains("INVARIANT TypeInvariant"))
    #expect(config.contains("INVARIANT Correctness"))

    let operators = try #require(bundle.imports.first { $0.name == "ZeroBasedSequenceOperators" })
    #expect(operators.tla.contains("rotation(sequence, shift)"))
    #expect(bundle.root.tla.contains("ZeroBasedSequenceOperators!rotation("))
    #expect(!bundle.root.tla.contains("Rotation("))
  }

  @Test("preserves both upstream configurations and typed initial values")
  func retainsUpstreamConfigurations() throws {
    let scenarios = LeastCircularSubstringChecks.scenarios.map(\.request)
    #expect(scenarios.count == 2)
    for (scenario, expected) in zip(scenarios, [(2, 6, 127), (3, 8, 9_841)]) {
      let machines = try scenario.initialMachines()
      #expect(machines.count == expected.2)
      #expect(Set(machines.map { $0.state.input }).count == expected.2)
      for machine in machines {
        #expect(machine.state.length == machine.state.input.count)
        #expect(Set(machine.state.input.keys) == Set(0..<machine.state.length))
        #expect(machine.state.input.values.allSatisfy { $0 >= 0 && $0 < expected.0 })
        #expect(machine.state.input.count <= expected.1)
        #expect(machine.state.failureLinks == Dictionary(uniqueKeysWithValues: (0...machine.state.length * 2).map { ($0, -1) }))
        #expect(machine.state.matched == -1 && machine.state.cursor == 1 && machine.state.bestStart == 0)
      }
    }
    #expect(try syntaxSpecification(LeastCircularSubstringModel.self, in: "../../Ports/Sources/UpstreamPorts/LeastCircularSubstring/LeastCircularSubstring.swift").description.actions.map(\.name) == [
      "L3", "L5", "L6", "L7", "L8", "L9", "L10", "L11", "L12", "L13", "L14", "LVR", "Terminating"
    ])
  }

  @Test("replays the published control route for an empty word and for 10")
  func replaysActionLabels() throws {
    let machines = try LeastCircularSubstringChecks.small.request.initialMachines()
    var empty = try #require(machines.first { $0.state.input.isEmpty })
    let emptyState = empty.state
    #expect(try empty.enabledActions() == [.checkCursor])
    try empty.step(.checkCursor)
    #expect(empty.state == emptyState)
    let emptyActions = try empty.enabledActions()
    let emptyTerminal = try #require(emptyActions.first)
    #expect(emptyActions.count == 1)
    #expect(try empty.formalCall(for: emptyTerminal).name == "Terminating")

    var pair = try #require(machines.first { $0.state.input == [0: 1, 1: 0] })
    let steps: [LeastCircularSubstringModel.Action] = [
      .checkCursor, .readFailureLink, .compareAfterMatch, .compareFirstCharacter, .compareStarts,
      .replaceCandidate, .clearFailureLink, .advanceCursor,
      .checkCursor, .readFailureLink, .compareAfterMatch, .compareFirstCharacter, .compareStarts,
      .clearFailureLink, .advanceCursor,
      .checkCursor, .readFailureLink, .compareAfterMatch, .compareFirstCharacter,
      .extendMatch, .advanceCursor, .checkCursor
    ]
    for step in steps {
      #expect(try pair.enabledActions() == [step])
      try pair.step(step)
    }
    #expect(pair.state.bestStart == 1)
    #expect(pair.state.failureLinks == [0: -1, 1: -1, 2: 0, 3: -1, 4: -1])
    let pairActions = try pair.enabledActions()
    let pairTerminal = try #require(pairActions.first)
    #expect(pairActions.count == 1)
    #expect(try pair.formalCall(for: pairTerminal).name == "Terminating")
  }
}
