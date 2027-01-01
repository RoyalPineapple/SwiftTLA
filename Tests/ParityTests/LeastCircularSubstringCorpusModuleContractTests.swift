import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
@testable import SwiftTLA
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

    let tla = bundle.root.tla
    #expect(bundle.imports.isEmpty)
    #expect(tla.contains("SwiftWords(a, b_) == UNION {[(0..n_ - 1) -> a] : n_ \\in 0..b_}"))
    let lines = tla.split(separator: "\n")
    let initial = try #require(lines.firstIndex(of: "Init =="))
    #expect(lines[initial...].dropFirst().prefix(while: { $0.hasPrefix("  ") }).contains {
      $0.contains("b \\in SwiftWords(0..CharSetSize - 1, MaxStringLength)")
    })
    #expect(lines.contains { $0.hasPrefix("TypeInvariant ==") })
    #expect(config.contains("CONSTANT CharSetSize = 2"))
    #expect(config.contains("CONSTANT MaxStringLength = 6"))
    #expect(config.contains("INVARIANT TypeInvariant"))
    #expect(config.contains("INVARIANT Correctness"))
    let rotation = try #require(lines.first { $0.hasPrefix("ZeroBasedSequenceOperators_rotation(sequence, shift) ==") })
    #expect(rotation.contains("ZeroBasedSequenceOperators_wrappedIndex("))
    let correctness = try #require(lines.first { $0.hasPrefix("Correctness ==") })
    #expect(correctness.contains("ZeroBasedSequenceOperators_rotation(sequence, k)"))
    #expect(!bundle.root.tla.contains("Rotation("))
  }

  @Test("preserves both upstream configurations and typed initial values")
  func retainsUpstreamConfigurations() throws {
    let scenarios = LeastCircularSubstringChecks.scenarios.map(\.request)
    #expect(scenarios.count == 2)
    for (scenario, expected) in zip(scenarios, [(2, 6, 127), (3, 8, 9_841)]) {
      let machines = try scenario.initialMachines()
      #expect(machines.count == expected.2)
      #expect(Set(machines.map { $0.input }).count == expected.2)
      for machine in machines {
        #expect(machine.length == machine.input.count)
        #expect(Set(machine.input.keys) == Set(0..<machine.length))
        #expect(machine.input.values.allSatisfy { $0 >= 0 && $0 < expected.0 })
        #expect(machine.input.count <= expected.1)
        #expect(machine.failureLinks == TotalMap(keys: 0...machine.length * 2, repeating: -1))
        #expect(machine.matched == -1 && machine.cursor == 1 && machine.bestStart == 0)
      }
    }
    let registered = try renderCorpusValidation(LeastCircularSubstringChecks.small.request)
    #expect(registered.actions.map(\.sourceName) == [
      "L3", "L5", "L6", "L7", "L8", "L9", "L10", "L11", "L12", "L13", "L14", "LVR", "Terminating"
    ])
  }

  @Test("replays the published control route for an empty word and for 10")
  func replaysActionLabels() throws {
    let machines = try LeastCircularSubstringChecks.small.request.initialMachines()
    var empty = try #require(machines.first { $0.input.isEmpty })
    let emptyState = empty
    #expect(try empty.enabledActions() == [.checkCursor])
    try empty.step(.checkCursor)
    #expect(empty.input == emptyState.input && empty.length == emptyState.length)
    #expect(empty.failureLinks == emptyState.failureLinks && empty.matched == emptyState.matched)
    #expect(empty.cursor == emptyState.cursor && empty.bestStart == emptyState.bestStart)
    let pc = try #require(TLAStateProjection.Token(validating: "position"))
    #expect(try emptyState.formalProjection(of: emptyState.snapshot).value(for: pc) == .string("L3"))
    #expect(try empty.formalProjection(of: empty.snapshot).value(for: pc) == .string("Done"))
    let emptyActions = try empty.enabledActions()
    let emptyTerminal = try #require(emptyActions.first)
    #expect(emptyActions.count == 1)
    #expect(try empty.formalCall(for: emptyTerminal).name == "Terminating")

    var pair = try #require(machines.first { $0.input == [0: 1, 1: 0] })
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
    #expect(pair.bestStart == 1)
    #expect(pair.failureLinks == TotalMap([0: -1, 1: -1, 2: 0, 3: -1, 4: -1]))
    let pairActions = try pair.enabledActions()
    let pairTerminal = try #require(pairActions.first)
    #expect(pairActions.count == 1)
    #expect(try pair.formalCall(for: pairTerminal).name == "Terminating")
  }
}
