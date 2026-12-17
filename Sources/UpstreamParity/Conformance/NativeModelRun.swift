import SwiftTLA
import SwiftTLACompiler

package struct ModelCheckResults: Equatable, Encodable, Sendable {
  package let properties: [String: PropertyResult]
  /// Nil means neither the model nor the validation configuration requested deadlock checking.
  package let deadlock: PropertyResult?

  package init(properties: [String: PropertyResult], deadlock: PropertyResult?) {
    self.properties = properties
    self.deadlock = deadlock
  }

  package var allSatisfied: Bool {
    properties.values.allSatisfy(\.isSatisfied) && (deadlock == nil || deadlock == .satisfied)
  }
}

package struct NativeModelRun: Sendable {
  package let rendered: RenderedSpecification
  package let graph: GraphRun
  package let checks: ModelCheckResults
  package let reachabilityTargets: [String: Set<CanonicalStateKey>]

  package init(rendered: RenderedSpecification, graph: GraphRun, checks: ModelCheckResults,
    reachabilityTargets: [String: Set<CanonicalStateKey>] = [:]) throws {
    guard Set(checks.properties.keys) == rendered.checkNames,
          Set(reachabilityTargets.keys) == rendered.reachabilityNames,
          (!rendered.checksDeadlock || checks.deadlock != nil) else {
      throw EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name, field: "native check coverage")
    }
    for (name, result) in checks.properties {
      if let targets = reachabilityTargets[name] {
        guard graph.isComparable, targets.isSubset(of: Set(graph.graph.states.keys)) else {
          throw EvidenceFormatError.invalidField(record: name, field: "reachability graph")
        }
        switch result {
        case .reached(let trace):
          try Self.validateReachabilityWitness(trace, name: name, targets: targets, graph: graph.graph)
        case .unreachable where targets.isEmpty: break
        case .unavailable: break
        default: throw EvidenceFormatError.invalidField(record: name, field: "reachability outcome")
        }
      } else {
        switch result {
        case .violated(let trace): try trace.validate(in: graph.graph)
        case .satisfied, .unavailable, .vacuous: break
        case .reached, .unreachable:
          throw EvidenceFormatError.invalidField(record: name, field: "unexpected reachability outcome")
        }
      }
    }
    if case .reached? = checks.deadlock { throw EvidenceFormatError.invalidField(record: "deadlock", field: "reachability outcome") }
    if case .unreachable? = checks.deadlock { throw EvidenceFormatError.invalidField(record: "deadlock", field: "reachability outcome") }
    if case .violated(let trace)? = checks.deadlock {
      try trace.validate(in: graph.graph)
      guard trace.cycleStartIndex == nil, let final = trace.steps.last,
            !graph.graph.hasOutgoingEdges(from: final.state) else {
        throw EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name, field: "deadlock counterexample")
      }
    }
    self.rendered = rendered
    self.graph = graph
    self.checks = checks
    self.reachabilityTargets = reachabilityTargets
  }

  package func validateReachabilityWitness(_ trace: GraphTrace, for name: String) throws {
    guard let targets = reachabilityTargets[name] else {
      throw EvidenceFormatError.invalidField(record: name, field: "undeclared reachability property")
    }
    try Self.validateReachabilityWitness(trace, name: name, targets: targets, graph: graph.graph)
  }

  private static func validateReachabilityWitness(_ trace: GraphTrace, name: String,
    targets: Set<CanonicalStateKey>, graph: CanonicalGraph) throws {
    try trace.validate(in: graph)
    guard trace.cycleStartIndex == nil, let final = trace.steps.last, targets.contains(final.state) else {
      throw EvidenceFormatError.invalidField(record: name, field: "reachability witness endpoint")
    }
  }

  package init<Machine: StateMachine>(
    _ native: ReachabilityGraph<Machine>,
    rendered: RenderedSpecification, checkingDeadlock: Bool = false, for finiteGraphCase: FiniteGraphCase? = nil,
    viewStarts: [Machine]? = nil
  ) throws {
    // The run below claims a complete full-state graph. A merged fingerprint hides whole states.
    guard !native.fingerprintOmittedSnapshots else {
      throw NativeValidationRunnerError.unavailable("distinct snapshots share a fingerprint")
    }
    guard native.safetyViolations.keys.allSatisfy(native.contains),
          native.reachabilityTargets.values.allSatisfy({ $0.allSatisfy(native.contains) }) else {
      throw EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name,
        field: "constraint-boundary counterexamples require evidence beyond the constrained graph")
    }
    let temporalNames = rendered.temporalNames
    let invariantNames = rendered.invariantNames
    let refinementNames = rendered.refinementNames
    let propertyNames = Machine.formalPropertyNames
    func propertyName(_ property: Machine.Property) throws -> String {
      guard let name = propertyNames[property] else {
        throw EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name, field: "undeclared native property")
      }
      return name
    }
    guard Set(propertyNames.keys) == Set(Machine.Property.allCases),
          Set(propertyNames.values).count == propertyNames.count,
          Set(try native.checking.properties.map(propertyName)) == rendered.checkNames,
          native.checking.checkDeadlock == rendered.checksDeadlock,
          native.behavior == rendered.behavior,
          temporalNames == Set(try native.temporalResults.keys.map(propertyName)),
          rendered.reachabilityNames == Set(try native.reachabilityResults.keys.map(propertyName)),
          Set(try native.refinementFailures.keys.map(propertyName)).isSubset(of: refinementNames) else {
      throw EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name, field: "native property declarations")
    }
    let renderedNames = Dictionary(uniqueKeysWithValues: (finiteGraphCase?.renderedActions ?? rendered.actions).map {
      ($0.sourceInvocationName, $0.renderedName)
    })
    func actionName(_ action: Machine.Action) throws -> String {
      let invocation = try native.formalCall(for: action).description
      return renderedNames[invocation] ?? invocation
    }
    let projectedStates = try NativeCanonicalStates(native)
    func stateKey(_ snapshot: Machine.Snapshot) throws -> CanonicalStateKey {
      try projectedStates.key(for: snapshot, in: native)
    }
    // A VIEW edge may point at a representative that the recorded action did not produce.
    func validateConcreteReplay(_ steps: [(action: Machine.Action?, state: Machine.Snapshot)]) throws {
      guard let viewStarts else { return }
      guard let first = steps.first, first.action == nil,
            var machine = viewStarts.first(where: { $0.snapshot == first.state }) else {
        throw ExplorationError.replayMismatch(step: 0)
      }
      for index in steps.indices.dropFirst() {
        let step = steps[index]
        if let action = step.action {
          guard let next = try machine.successor(for: action, matching: step.state) else {
            throw ExplorationError.replayMismatch(step: index)
          }
          machine = next
        } else if machine.snapshot != step.state {
          throw ExplorationError.replayMismatch(step: index)
        }
      }
    }
    func path(_ steps: [(action: Machine.Action?, state: Machine.Snapshot)]) throws -> GraphTrace {
      try validateConcreteReplay(steps)
      return GraphTrace(id: "native-path", steps: try steps.map {
        GraphTraceStep(state: try stateKey($0.state), action: try $0.action.map(actionName))
      })
    }
    func lasso(_ witness: FairLassoWitness<Machine.Snapshot, Machine.Action?>) throws -> GraphTrace {
      let trace = try GraphTrace(id: "native-lasso", witness: witness, stateKey: stateKey, actionName: actionName)
      if viewStarts != nil {
        let prefix = zip([nil] + witness.prefixActions, witness.prefix)
        let cycle = zip(witness.cycleActions, witness.cycle.dropFirst())
        try validateConcreteReplay((Array(prefix) + Array(cycle)).map { (action: $0.0, state: $0.1) })
      }
      return trace
    }
    let noFinding: PropertyResult = native.checkingContextAccess?.mayDependOnTraversal == true ? .unavailable : .satisfied
    var properties = Dictionary(uniqueKeysWithValues: invariantNames.map { ($0, noFinding) })
    var deadlock: PropertyResult? = native.checking.checkDeadlock || checkingDeadlock ? noFinding : nil
    var paths: [Machine.Snapshot: GraphTrace] = [:]
    func trace(to snapshot: Machine.Snapshot) throws -> GraphTrace {
      if let cached = paths[snapshot] { return cached }
      let result = try path(native.trace(to: snapshot))
      paths[snapshot] = result
      return result
    }
    let reachabilityTargets = try Dictionary(uniqueKeysWithValues: native.reachabilityTargets.map {
      (try propertyName($0.key), try Set($0.value.map(stateKey)))
    })
    for (property, result) in native.reachabilityResults {
      let name = try propertyName(property)
      switch result {
      case .reached(let snapshot): properties[name] = .reached(try trace(to: snapshot))
      case .unreachable: properties[name] = .unreachable
      case .notReachedWithinView, .notReachedWithinTraversal: properties[name] = .unavailable
      }
    }
    let failures = try native.safetyViolations.sorted { try stateKey($0.key) < stateKey($1.key) }
    for (snapshot, violations) in failures {
      for violation in violations {
        switch violation {
        case .invariant(let property):
          let name = try propertyName(property)
          guard invariantNames.contains(name) else {
            throw EvidenceFormatError.invalidField(record: name, field: "undeclared native invariant")
          }
          if properties[name] == noFinding { properties[name] = .violated(try trace(to: snapshot)) }
        case .deadlock:
          guard native.checking.checkDeadlock else {
            throw EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name, field: "unexpected deadlock check")
          }
          if deadlock == noFinding { deadlock = .violated(try trace(to: snapshot)) }
        }
      }
    }
    if checkingDeadlock && !native.checking.checkDeadlock {
      if let first = try native.deadlockedStates.min(by: { try stateKey($0) < stateKey($1) }) {
        deadlock = .violated(try trace(to: first))
      }
    }
    for property in native.checking.properties {
      let name = try propertyName(property)
      guard refinementNames.contains(name) else { continue }
      switch native.refinementVerdict(for: property) {
      case .satisfied: properties[name] = .satisfied
      case .unavailable(.noFairBehavior): properties[name] = .vacuous
      case .unavailable: properties[name] = .unavailable
      case .violated(let failure):
        let witness: GraphTrace
        switch failure {
        case .initialState(let snapshot): witness = try trace(to: snapshot)
        case .transition(let source, let action, let target):
          witness = try path(native.trace(to: source) + [(action, target)])
        case .fairness(_, let cycle): witness = try lasso(cycle)
        }
        properties[name] = .violated(witness)
      }
    }
    for (property, analysis) in native.temporalResults {
      let name = try propertyName(property)
      switch analysis.status {
      case .satisfied: properties[name] = .satisfied
      case .unavailable: properties[name] = .unavailable
      case .vacuous: properties[name] = .vacuous
      case .violated:
        if let prefix = analysis.safetyPrefix {
          // Graph-only evidence cannot certify an edge to an excluded snapshot.
          guard !prefix.isOutsideRetainedGraph else {
            properties[name] = .unavailable
            continue
          }
          let steps = zip([nil] + prefix.actions, prefix.states).map { (action: $0.0, state: $0.1) }
          properties[name] = .violated(try path(steps))
        } else if let witness = analysis.witness {
          properties[name] = .violated(try lasso(witness))
        } else {
          throw EvidenceFormatError.invalidField(record: name, field: "missing native temporal witness")
        }
      }
    }
    let canonical = try CanonicalGraph(native, projectedStates: projectedStates,
      renderedActionNames: renderedNames)
    let graph = try GraphRun(isComplete: true, graph: canonical,
      observableActions: canonical.observedActions, outcome: .noViolation, usesView: viewStarts != nil)
    try self.init(rendered: rendered, graph: graph, checks: .init(properties: properties, deadlock: deadlock),
      reachabilityTargets: reachabilityTargets)
  }
}
