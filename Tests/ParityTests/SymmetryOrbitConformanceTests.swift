import Testing
import SwiftTLA
import SwiftTLACompiler
import UpstreamParity

struct SymmetryOrbitConformanceTests {
  @Test("Orbit permutation preserves record field names while renaming member values")
  func recordFieldNamesRemainFixed() throws {
    let permutation = try SymmetryPermutation(constantMapping: ["A": "B", "B": "A"])
    let state = CanonicalState(bindings: ["payload": .record(["A": .constant("B")])])
    #expect(try permutation.apply(state).bindings["payload"] == .record(["A": .constant("A")]))
  }

  @Test("Complete symmetry graphs retain deadlock findings without treating them as truncation")
  func completeDeadlockGraphsAgree() throws {
    let states = [state("A"), state("B")]
    let raw = try run(states: states, edges: [], outcome: .deadlock(states[0].key))
    let tlc = try run(states: [states[1]], edges: [], outcome: .deadlock(states[1].key))
    if case .exact = try compareSymmetryOrbits(comparisonInput(
      swiftRaw: raw, tlcRaw: raw, tlcReduced: tlc)) {} else {
      Issue.record("Expected complete graph and deadlock agreement")
    }
    let unchecked = try run(states: [states[1]], edges: [])
    guard case .difference(let differences) = try compareSymmetryOrbits(comparisonInput(
      swiftRaw: raw, tlcRaw: raw, tlcReduced: unchecked)) else {
      Issue.record("A missing deadlock result must differ")
      return
    }
    #expect(differences.map(\.kind) == [.checkOutcome])
    let falseDeadlock = try run(states: states, outcome: .deadlock(states[0].key))
    guard case .difference(let invalid) = try compareSymmetryOrbits(comparisonInput(
      swiftRaw: falseDeadlock, tlcRaw: raw, tlcReduced: tlc)) else {
      Issue.record("A state with an outgoing edge cannot witness a deadlock")
      return
    }
    #expect(invalid.map(\.kind) == [.incompleteRun])
  }

  @Test("A reduced representative outside its declared orbit is rejected")
  func reducedRepresentativeOutsideOrbitIsRejected() throws {
    let input = try fixture(reducedStates: [state("C")])
    #expect(throws: SymmetryOrbitError.reducedStateOutsideOrbit(
      stateID: state("C").key.canonicalEncoding
    )) {
      _ = try compareSymmetryOrbits(input)
    }
  }

  @Test("Matched raw and reduced graphs produce canonical orbit evidence")
  func matchedGraphsProduceExactOrbitEvidence() throws {
    let input = try fixture(reducedStates: [state("A")])
    guard case .exact(let comparison) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected exact orbit comparison")
      return
    }
    #expect(comparison.caseID == "scope-2")
    #expect(comparison.orbits.count == 1)
    #expect(comparison.orbits[0].members == [
      state("A").key.canonicalEncoding,
      state("B").key.canonicalEncoding
    ].sorted())
    #expect(comparison.orbits[0].semanticRepresentative == state("A").key.canonicalEncoding)
    #expect(comparison.quotientTransitions.count == 1)
  }

  @Test("A declared symmetry cannot hide a non-equivariant transition")
  func asymmetricRawTransitionCannotPassQuotientComparison() throws {
    let states = [state("A"), state("B")]
    let rawEdge = CanonicalEdge(source: states[0].key, action: "step", target: states[1].key)
    let raw = try GraphRun(
      isComplete: true,
      graph: CanonicalGraph(initialStates: states, states: states, edges: [rawEdge]),
      observableActions: ["step"], outcome: .noViolation
    )
    let reduced = try run(states: [states[0]], edges: [CanonicalEdge(
      source: states[0].key, action: "step", target: states[0].key
    )])
    let input = try comparisonInput(swiftRaw: raw, tlcRaw: raw, tlcReduced: reduced)
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("A quotient match must not establish an invalid symmetry")
      return
    }
    #expect(differences.map(\.kind) == [.unsoundSymmetry])
    #expect(differences[0].detail.contains("does not preserve transition"))
  }

  @Test("A declared symmetry must preserve the complete initial-state set")
  func asymmetricInitialStatesCannotPassQuotientComparison() throws {
    let states = [state("A"), state("B")]
    let edges = [
      CanonicalEdge(source: states[0].key, action: "step", target: states[1].key),
      CanonicalEdge(source: states[1].key, action: "step", target: states[0].key)
    ]
    let raw = try run(states: states, edges: edges, initialStates: [states[0]])
    let reduced = try run(states: [states[0]], edges: [CanonicalEdge(
      source: states[0].key, action: "step", target: states[0].key
    )])
    let input = try comparisonInput(swiftRaw: raw, tlcRaw: raw, tlcReduced: reduced)
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("A quotient match must not hide an asymmetric initial state")
      return
    }
    #expect(differences.map(\.kind) == [.unsoundSymmetry])
    #expect(differences[0].detail.contains("non-initial state"))
  }

  @Test("A noncanonical TLC representative preserves the same orbit")
  func noncanonicalTLCRepresentativePreservesOrbit() throws {
    let input = try fixture(reducedStates: [state("B")])
    guard case .exact(let comparison) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected exact orbit comparison")
      return
    }
    #expect(comparison.orbits[0].tlcExecutableRepresentative == state("B").key.canonicalEncoding)
  }

  @Test("Raw graph differences produce structured comparison differences")
  func rawGraphDifferenceIsStructured() throws {
    let rawStates = [state("A"), state("B")]
    let reducedStates = [state("A")]
    let input = try comparisonInput(
      swiftRaw: run(states: rawStates),
      tlcRaw: run(states: [state("A")]),
      tlcReduced: run(states: reducedStates)
    )
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected a structured difference")
      return
    }
    #expect(differences.map(\.kind).contains(.rawGraph))
  }

  @Test("Raw edge differences produce structured comparison differences")
  func rawEdgeDifferenceIsStructured() throws {
    let states = [state("A"), state("B")]
    let swiftRaw = try run(states: states)
    let tlcRaw = try run(states: states, edges: [
      CanonicalEdge(source: states[1].key, action: "step", target: states[0].key)
    ])
    let input = try comparisonInput(
      swiftRaw: swiftRaw,
      tlcRaw: tlcRaw,
      tlcReduced: run(states: [state("A")])
    )
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected a structured difference")
      return
    }
    #expect(differences.map(\.kind).contains(.rawGraph))
  }

  @Test("Incomplete exploration cannot produce exact orbit evidence")
  func incompleteExplorationIsStructured() throws {
    let states = [state("A"), state("B")]
    let input = try comparisonInput(
      swiftRaw: run(states: states, outcome: .incomplete(reason: "state limit"), isComplete: false),
      tlcRaw: run(states: states),
      tlcReduced: run(states: [state("A")])
    )
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected a structured difference")
      return
    }
    #expect(differences.map(\.kind) == [.incompleteRun])
  }

  @Test("Reduced initial states must represent the raw initial orbits")
  func reducedInitialStateDifferenceIsStructured() throws {
    let rawStates = [state("A"), state("B"), state("Z")]
    let rawEdges = [
      CanonicalEdge(source: rawStates[0].key, action: "step", target: rawStates[1].key),
      CanonicalEdge(source: rawStates[1].key, action: "step", target: rawStates[0].key),
      CanonicalEdge(source: rawStates[2].key, action: "step", target: rawStates[2].key)
    ]
    let reducedEdges = [
      CanonicalEdge(source: rawStates[2].key, action: "step", target: rawStates[2].key),
      CanonicalEdge(source: rawStates[0].key, action: "step", target: rawStates[0].key)
    ]
    let input = try comparisonInput(
      swiftRaw: run(states: rawStates, edges: rawEdges, initialStates: Array(rawStates.prefix(2))),
      tlcRaw: run(states: rawStates, edges: rawEdges, initialStates: Array(rawStates.prefix(2))),
      tlcReduced: run(states: [rawStates[2], rawStates[0]], edges: reducedEdges)
    )
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected a structured difference")
      return
    }
    #expect(differences.map(\.kind) == [.reducedInitialStates])
  }

  @Test("A reduced graph cannot use an undeclared action")
  func undeclaredReducedActionIsStructured() throws {
    let rawStates = [state("A"), state("B")]
    let reducedState = state("A")
    let input = try comparisonInput(
      swiftRaw: run(states: rawStates),
      tlcRaw: run(states: rawStates),
      tlcReduced: run(states: [reducedState], edges: [CanonicalEdge(
        source: reducedState.key,
        action: "other",
        target: reducedState.key
      )])
    )
    guard case .difference(let differences) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected a structured difference")
      return
    }
    #expect(differences.map(\.kind) == [.undeclaredAction])
  }

  @Test("Orbit derivation closes a generator group before partitioning states")
  func orbitDerivationUsesGeneratorClosure() throws {
    let derivation = try SymmetryOrbitDerivation(
      states: [state("A"), state("B"), state("C")],
      permutations: [try SymmetryPermutation(constantMapping: ["A": "B", "B": "C", "C": "A"])],
      maximumPermutationCount: 3
    )
    #expect(derivation.orbits.count == 1)
    #expect(derivation.orbits[0].count == 3)
  }

  @Test("Orbit derivation stops at the declared permutation limit")
  func orbitDerivationEnforcesPermutationLimit() throws {
    #expect(throws: SymmetryOrbitError.permutationLimitExceeded(required: 3, limit: 2)) {
      _ = try SymmetryOrbitDerivation(
        states: [state("A"), state("B"), state("C")],
        permutations: [try SymmetryPermutation(
          constantMapping: ["A": "B", "B": "C", "C": "A"]
        )],
        maximumPermutationCount: 2
      )
    }
  }

  @Test("Orbit derivation rejects duplicate states")
  func orbitDerivationRejectsDuplicateStates() throws {
    let duplicate = state("A")
    #expect(throws: CanonicalGraphError.duplicateState(duplicate.key)) {
      _ = try SymmetryOrbitDerivation(
        states: [duplicate, duplicate],
        permutations: [try SymmetryPermutation(constantMapping: ["A": "A"])],
        maximumPermutationCount: 1
      )
    }
  }

  @Test("Quotient projection deduplicates equivalent labeled raw edges")
  func quotientProjectionIsDeduplicated() throws {
    let rawStates = [state("A"), state("B")]
    let rawEdges = [
      CanonicalEdge(source: rawStates[0].key, action: "step", target: rawStates[1].key),
      CanonicalEdge(source: rawStates[1].key, action: "step", target: rawStates[0].key)
    ]
    let reducedState = state("A")
    let reducedEdges = [CanonicalEdge(
      source: reducedState.key,
      action: "step",
      target: reducedState.key
    )]
    let input = try comparisonInput(
      swiftRaw: run(states: rawStates, edges: rawEdges),
      tlcRaw: run(states: rawStates, edges: rawEdges),
      tlcReduced: run(states: [reducedState], edges: reducedEdges)
    )
    guard case .exact(let comparison) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected exact orbit comparison")
      return
    }
    #expect(comparison.quotientTransitions.count == 1)
  }

  @Test("Action identity follows the executable source representative")
  func actionIdentityFollowsExecutableSourceRepresentative() throws {
    let states = [state("A"), state("B")]
    let rawEdges = [
      CanonicalEdge(source: states[0].key, action: "Choose__0", target: states[0].key),
      CanonicalEdge(source: states[1].key, action: "Choose__1", target: states[1].key)
    ]
    let input = try comparisonInput(
      swiftRaw: run(states: states, edges: rawEdges),
      tlcRaw: run(states: states, edges: rawEdges),
      tlcReduced: run(states: [states[1]], edges: [rawEdges[1]]),
      renderedActions: nestedChooseActions()
    )
    guard case .exact(let comparison) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected exact orbit comparison")
      return
    }
    #expect(comparison.quotientTransitions.map(\.action) == ["Choose__0"])
  }

  @Test("Actions remain distinct when the source state distinguishes their arguments")
  func sourceStatePreservesDistinctActionOrbits() throws {
    let states = [state("A"), state("B")]
    let rawEdges = [
      CanonicalEdge(source: states[0].key, action: "Choose__0", target: states[0].key),
      CanonicalEdge(source: states[0].key, action: "Choose__1", target: states[1].key),
      CanonicalEdge(source: states[1].key, action: "Choose__1", target: states[1].key),
      CanonicalEdge(source: states[1].key, action: "Choose__0", target: states[0].key)
    ]
    let input = try comparisonInput(
      swiftRaw: run(states: states, edges: rawEdges),
      tlcRaw: run(states: states, edges: rawEdges),
      tlcReduced: run(states: [states[1]], edges: [
        CanonicalEdge(source: states[1].key, action: "Choose__1", target: states[1].key),
        CanonicalEdge(source: states[1].key, action: "Choose__0", target: states[1].key)
      ]),
      renderedActions: nestedChooseActions()
    )
    guard case .exact(let comparison) = try compareSymmetryOrbits(input) else {
      Issue.record("Expected exact orbit comparison")
      return
    }
    #expect(comparison.quotientTransitions.count == 2)
  }

  @Test("The declared action plan is closed under symmetry")
  func actionPlanMustBeClosedUnderSymmetry() throws {
    let states = [state("A"), state("B")]
    let edge = CanonicalEdge(source: states[1].key, action: "Choose__0", target: states[1].key)
    let rawRun = try run(states: states, edges: [edge])
    let reduced = try run(states: [states[1]], edges: [edge])
    let input = try comparisonInput(
      swiftRaw: rawRun,
      tlcRaw: rawRun,
      tlcReduced: reduced,
      renderedActions: [nestedChooseActions()[0]]
    )
    #expect(throws: SymmetryOrbitError.actionPlanNotClosed(action: "Choose__0")) {
      _ = try compareSymmetryOrbits(input)
    }
  }

  private func state(_ member: String) -> CanonicalState {
    CanonicalState(bindings: ["members": .constant(member)])
  }

  private func nestedChooseActions() -> [RenderedAction] {
    ["A", "B"].enumerated().map { index, member in
      RenderedAction(
        sourceName: "Choose",
        arguments: [.tuple([
          .constant(member),
          .record(["member": .constant(member)])
        ])],
        renderedName: "Choose__\(index)"
      )
    }
  }

  private func run(
    states: [CanonicalState],
    edges: [CanonicalEdge]? = nil,
    initialStates: [CanonicalState]? = nil,
    outcome: GraphRunOutcome = .noViolation,
    isComplete: Bool = true
  ) throws -> GraphRun {
    let edges = edges ?? (states.count > 1
      ? [CanonicalEdge(source: states[0].key, action: "step", target: states[1].key)]
      : [CanonicalEdge(source: states[0].key, action: "step", target: states[0].key)])
    return try GraphRun(
      isComplete: isComplete,
      graph: CanonicalGraph(initialStates: initialStates ?? states, states: states, edges: edges),
      observableActions: Set(edges.map(\.action)),
      outcome: outcome
    )
  }

  private func fixture(
    reducedStates: [CanonicalState]
  ) throws -> SymmetryOrbitComparisonInput {
    let rawStates = [state("A"), state("B")]
    let rawEdges = [
      CanonicalEdge(source: rawStates[0].key, action: "step", target: rawStates[1].key),
      CanonicalEdge(source: rawStates[1].key, action: "step", target: rawStates[0].key)
    ]
    let reducedEdges = [CanonicalEdge(
      source: reducedStates[0].key, action: "step", target: reducedStates[0].key
    )]
    return try comparisonInput(
      swiftRaw: run(states: rawStates, edges: rawEdges),
      tlcRaw: run(states: rawStates, edges: rawEdges),
      tlcReduced: run(states: reducedStates, edges: reducedEdges)
    )
  }

  private func comparisonInput(
    swiftRaw: GraphRun,
    tlcRaw: GraphRun,
    tlcReduced: GraphRun,
    renderedActions: [RenderedAction] = [
      RenderedAction(sourceName: "step", arguments: [], renderedName: "step")
    ]
  ) throws -> SymmetryOrbitComparisonInput {
    try SymmetryOrbitComparisonInput(
      caseID: "scope-2",
      swiftRaw: swiftRaw,
      tlcRaw: tlcRaw,
      tlcReduced: tlcReduced,
      renderedActions: renderedActions,
      permutations: [
        try SymmetryPermutation(constantMapping: ["A": "A", "B": "B"]),
        try SymmetryPermutation(constantMapping: ["A": "B", "B": "A"])
      ],
      maximumPermutationCount: 2
    )
  }
}
