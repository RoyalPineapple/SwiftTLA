import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

struct TemporalSymmetryCheckTests {
  @Test("Declared symmetry preserves the complete generated-machine graph")
  func declaredSymmetryPreservesGeneratedGraph() throws {
    for symmetryCase in try registeredManifest().symmetryCases {
      let scope = symmetryCase.scope
      let generated = try generatedSymmetryConformance(
        scope: scope, maximumStates: symmetryCase.rawExploration.maximumStateLimit)
      let native = generated.native
      let rendered = native.rendered
      #expect(native.graph.isComplete)
      #expect(native.graph.graph.states.count == 1 << scope)
      #expect(native.graph.graph.initialStateKeys.count == 1)
      #expect(native.graph.graph.edges.count == scope * (1 << (scope - 1)))
      let checked = try TemporalSymmetryCheck().checkedSymmetryGraph(native)
      #expect(checked.graph == native.graph.graph)
      guard case .deadlock(let deadlocked) = checked.outcome else {
        Issue.record("The generated machine must retain a deadlock verdict")
        continue
      }
      #expect(!checked.graph.hasOutgoingEdges(from: deadlocked))
      #expect(checked.trace?.steps.last?.state == deadlocked)
      #expect(try rendered.tlaBundle(symmetryReduction: .disabled).cfg.contains("SYMMETRY") == false)
      #expect(try rendered.tlaBundle(symmetryReduction: symmetryCase.reducedExploration.symmetryReduction)
        .cfg.contains("SYMMETRY memberSymmetry\n"))
      #expect(rendered.actions.map(\.arguments) == generated.members.map { [$0] })
      #expect(rendered.actions.allSatisfy { $0.sourceName == "Choose" })
      #expect(throws: EvidenceFormatError.self) {
        try rendered.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 0))
      }
      let initialKey = try #require(native.graph.graph.initialStateKeys.first)
      let initial = try #require(native.graph.graph.states[initialKey])
      let allZero = try CanonicalValue.function(generated.members.map {
        try CanonicalFunctionEntry(key: CanonicalValue($0), value: .integer(0))
      })
      #expect(initial.bindings["chosen"] == allZero)
    }
  }

  @Test("a two-member quotient preserves the graph without giving a trace a different actor at its join")
  func symmetryKeepsOneConcretePathIdentity() throws {
    typealias Model = SymmetryConformanceScope2
    let generated = try generatedSymmetryConformance(scope: 2, maximumStates: 4)
    let native = generated.native
    let raw = try TemporalSymmetryCheck().checkedSymmetryGraph(native)
    let initial = try #require(try Model.Machine.initialMachines().first)
    let a: Model.Action = .choose(member: .m0)
    let b: Model.Action = .choose(member: .m1)
    let aLabel = try #require(native.rendered.actions.first { $0.arguments == [.constant("m0")] }).renderedName
    let bLabel = try #require(native.rendered.actions.first { $0.arguments == [.constant("m1")] }).renderedName
    let swap = try SymmetryPermutation(constantMapping: ["m0": "m1", "m1": "m0"])

    let start = try CanonicalState(initial.formalProjection(of: initial.snapshot))
    #expect(raw.graph.initialStateKeys == [start.key])
    #expect(try swap.apply(start).key == start.key)
    #expect(try initial.isEnabled(a) && initial.isEnabled(b))

    var firstA = initial
    var firstB = initial
    try firstA.send(a)
    try firstB.send(b)
    #expect(firstA.snapshot != initial.snapshot && firstB.snapshot != initial.snapshot)
    #expect(try !firstA.isEnabled(a) && firstA.isEnabled(b))
    #expect(try !firstB.isEnabled(b) && firstB.isEnabled(a))
    let stateA = try CanonicalState(firstA.formalProjection(of: firstA.snapshot))
    let stateB = try CanonicalState(firstB.formalProjection(of: firstB.snapshot))
    #expect(try swap.apply(stateA) == stateB)
    #expect(try swap.apply(stateB) == stateA)
    var endA = firstA
    var endB = firstB
    try endA.send(b)
    try endB.send(a)
    #expect(endA.snapshot == endB.snapshot)
    #expect(try endA.successors().isEmpty)
    let end = try CanonicalState(endA.formalProjection(of: endA.snapshot))
    #expect(try swap.apply(end) == end)

    let expected = try CanonicalGraph(initialStates: [start], states: [start, stateA, stateB, end], edges: [
      .init(source: start.key, action: aLabel, target: stateA.key),
      .init(source: start.key, action: bLabel, target: stateB.key),
      .init(source: stateA.key, action: bLabel, target: end.key),
      .init(source: stateB.key, action: aLabel, target: end.key)
    ])
    #expect(raw.graph == expected)

    let quotient = try GraphRun(isComplete: true,
      graph: CanonicalGraph(initialStates: [start], states: [start, stateA, end], edges: [
        .init(source: start.key, action: aLabel, target: stateA.key),
        .init(source: stateA.key, action: bLabel, target: end.key)
      ]), observableActions: [aLabel, bLabel], outcome: .deadlock(end.key))
    let input = try SymmetryOrbitComparisonInput(caseID: "consistent-scope-2", swiftRaw: raw, tlcRaw: raw,
      tlcReduced: quotient, renderedActions: native.rendered.actions, permutations: [swap], maximumPermutationCount: 2)
    guard case .exact(let comparison) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected the independently enumerated quotient to match")
      return
    }
    #expect(comparison.orbits.map(\.members.count).sorted() == [1, 1, 2])

    let concrete = GraphTrace(id: "consistent", steps: [
      .init(state: start.key, action: nil), .init(state: stateA.key, action: aLabel), .init(state: end.key, action: bLabel)
    ])
    try concrete.validate(in: raw.graph)
    // The second edge would be legal from the other representative of the singleton-chosen orbit.
    let crossed = GraphTrace(id: "crossed", steps: [
      .init(state: start.key, action: nil), .init(state: stateA.key, action: aLabel), .init(state: end.key, action: aLabel)
    ])
    let wrong = CanonicalEdge(source: stateA.key, action: aLabel, target: end.key)
    #expect(throws: GraphRunError.traceEdgeMissing(wrong)) { try crossed.validate(in: raw.graph) }
  }

  @Test("expected violations require a counterexample result, never an unavailable check")
  func expectedVerdictsRejectMissingAndOppositeResults() throws {
    let model = try temporalConformanceRun(fairness: .none, maximumStates: 10)
    let violation = try #require(model.checks.properties["AlwaysP"])
    #expect(ValidationExpectation.violated.accepts(violation))
    #expect(!ValidationExpectation.satisfied.accepts(violation))
    #expect(ValidationExpectation.satisfied.accepts(.satisfied))
    #expect(!ValidationExpectation.violated.accepts(.satisfied))
    #expect(!ValidationExpectation.satisfied.accepts(.unavailable))
    #expect(!ValidationExpectation.violated.accepts(.unavailable))
  }

  @Test("Temporal cases preserve bounded fairness outcomes")
  func temporalCasesPreserveFairnessOutcomes() throws {
    let zero = CanonicalState(bindings: ["x": .integer(0)])
    let one = CanonicalState(bindings: ["x": .integer(1)])
    let two = CanonicalState(bindings: ["x": .integer(2)])
    let expected = try CanonicalGraph(initialStates: [zero], states: [zero, one, two], edges: [
      .init(source: zero.key, action: "A", target: two.key),
      .init(source: zero.key, action: "B", target: one.key),
      .init(source: one.key, action: "C", target: zero.key),
      .init(source: two.key, action: "Stay", target: two.key)
    ])
    let cases = try registeredManifest().temporalCases
    #expect(cases.map(\.fairness) == [.none, .weak, .strong])
    for temporalCase in cases {
      let model = try temporalConformanceRun(fairness: temporalCase.fairness, maximumStates: 10)
      #expect(Set(model.checks.properties.keys) == ["AlwaysP", "EventuallyP", "AlwaysEventuallyP",
        "EventuallyAlwaysP", "LeadsToPQ", "LeavesZero"])
      #expect(model.graph.isComplete)
      #expect(model.checks.deadlock == .satisfied)
      #expect(model.graph.graph == expected)
      #expect(model.graph.trace == nil)
      #expect(Set(model.rendered.actions.map(\.sourceInvocationName)) == ["A", "B", "C", "Stay"])
      #expect(model.rendered.tlaBundle.cfg.contains("CHECK_DEADLOCK TRUE"))
      let selected = try model.rendered.tlaBundle(checking: ["AlwaysP"], checkDeadlock: false)
      #expect(selected.cfg.contains("INVARIANT TypeOK\n"))
      #expect(selected.cfg.contains("PROPERTY AlwaysP\n"))
      #expect(!selected.cfg.contains("PROPERTY EventuallyP\n"))
      #expect(selected.cfg.contains("CHECK_DEADLOCK FALSE\n"))
      #expect(throws: EvidenceFormatError.self) {
        try model.rendered.tlaBundle(checking: ["NoSuchProperty"], checkDeadlock: false)
      }
      let tla = model.rendered.tlaBundle.root.tla
      #expect(tla.contains("WF_") == (temporalCase.fairness == .weak))
      #expect(tla.contains("SF_") == (temporalCase.fairness == .strong))
      #expect(model.checks.properties.values.allSatisfy { $0 != .unavailable })
      for (property, native) in model.checks.properties {
        let expectation = try #require(temporalCase.expectedProperties[property])
        #expect(expectation.accepts(native))
        if case .violated(let trace) = native {
          try trace.validate(in: model.graph.graph)
        }
      }
      #expect(throws: ExplorationError.stateLimitExceeded(2)) {
        try temporalConformanceRun(fairness: temporalCase.fairness, maximumStates: 2)
      }
    }
  }

  @Test("Temporal cases require unreduced Swift exploration")
  func temporalCasesRejectSymmetryReduction() throws {
    let temporalCase = try #require(try registeredManifest().temporalCases.first)

    #expect(throws: EvidenceFormatError.self) {
      _ = try TemporalCase(
        id: temporalCase.id,
        fairness: temporalCase.fairness,
        exploration: FiniteExplorationConfiguration(
          maximumStateLimit: temporalCase.exploration.maximumStateLimit,
          symmetryReduction: .enabled(maximumPermutationCount: 2)
        ),
        expectedProperties: temporalCase.expectedProperties
      )
    }
  }

  @Test("Temporal and symmetry cases retain unavailable outcomes")
  func unavailableCasesRetainOutcomes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "TemporalSymmetryCheckTests-\(UUID())",
      isDirectory: true
    )
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appendingPathComponent("TemporalFixture.tla")
    try Data("---- MODULE TemporalFixture ----\n====\n".utf8).write(to: source)
    let exploration = try FiniteExplorationConfiguration(
      maximumStateLimit: 10,
      symmetryReduction: .disabled
    )
    let temporalCase = try TemporalCase(
      id: "temporal",
      fairness: .none,
      exploration: exploration,
      expectedProperties: try #require(registeredManifest().temporalCases.first).expectedProperties
    )
    let symmetryCase = try SymmetryCase(
      id: "symmetry",
      scope: 2,
      rawExploration: exploration,
      reducedExploration: try .init(
        maximumStateLimit: 10,
        symmetryReduction: .enabled(maximumPermutationCount: 2)
      )
    )
    let output = root.appendingPathComponent("evidence", isDirectory: true)
    let outcomes = try TemporalSymmetryCheck().run(.init(
      manifest: try .init(temporalCases: [temporalCase], symmetryCases: [symmetryCase]),
      projectRoot: root,
      outputDirectory: output,
      toolRoot: root.appendingPathComponent("missing-toolchain", isDirectory: true),
      referencePin: try testReferencePin()
    ))

    #expect(outcomes.count == 8)
    #expect(outcomes.allSatisfy { $0.outcome == .unavailable })
    #expect(Set(outcomes.map(\.caseID)) == ["temporal-properties-AlwaysP", "temporal-properties-EventuallyP",
      "temporal-properties-AlwaysEventuallyP", "temporal-properties-EventuallyAlwaysP", "temporal-properties-LeadsToPQ",
      "temporal-properties-LeavesZero", "temporal-deadlock", "symmetry"])
    let modelDirectory = output.appendingPathComponent("temporal")
    #expect(FileManager.default.fileExists(atPath: modelDirectory.appendingPathComponent("swift-graph.jsonl").path))
    #expect(FileManager.default.fileExists(atPath: modelDirectory.appendingPathComponent("source-input").path))
    for caseID in outcomes.map(\.caseID) {
      let directory: URL
      switch caseID {
      case "symmetry": directory = output.appendingPathComponent(caseID)
      case "temporal-deadlock": directory = modelDirectory.appendingPathComponent("deadlock")
      default:
        directory = modelDirectory.appendingPathComponent("properties")
          .appendingPathComponent(String(caseID.dropFirst("temporal-properties-".count)))
      }
      #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("swift-graph.jsonl").path))
      let record = try #require(try JSONSerialization.jsonObject(
        with: Data(contentsOf: directory.appendingPathComponent("case-outcome.json"))
      ) as? [String: String])
      #expect(record["caseID"] == caseID)
      #expect(record["outcome"] == TemporalSymmetryOutcome.unavailable.rawValue)
      #expect(record["diagnostic"]?.isEmpty == false)
      if caseID != "symmetry" {
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("check-error.txt").path))
      }
    }
  }

  private func registeredManifest() throws -> TemporalSymmetryManifest {
    try JSONDecoder().decode(
      TemporalSymmetryManifest.self,
      from: Data(contentsOf: projectURL(
        "Verification/TemporalSymmetryConformance/cases.json"))
    )
  }
}
