import Foundation
import SwiftTLANativeCompiler
import SwiftTLA

package struct TemporalSymmetryCheckOutcome: Equatable, Sendable {
  package let caseID: String
  package let outcome: TemporalSymmetryOutcome
  package let diagnostic: String

  package init(
    caseID: String,
    outcome: TemporalSymmetryOutcome,
    diagnostic: String
  ) throws {
    guard !caseID.isEmpty, !diagnostic.isEmpty else {
      throw EvidenceFormatError.invalidField(record: caseID, field: "case run")
    }
    self.caseID = caseID
    self.outcome = outcome
    self.diagnostic = diagnostic
  }
}

package struct TemporalSymmetryCheckRequest: Sendable {
  package let manifest: TemporalSymmetryManifest
  package let projectRoot: URL
  package let outputDirectory: URL
  package let toolRoot: URL
  package let referencePin: TLCReferencePin

  package init(
    manifest: TemporalSymmetryManifest,
    projectRoot: URL,
    outputDirectory: URL,
    toolRoot: URL,
    referencePin: TLCReferencePin
  ) {
    self.manifest = manifest
    self.projectRoot = projectRoot
    self.outputDirectory = outputDirectory
    self.toolRoot = toolRoot
    self.referencePin = referencePin
  }
}

package struct TemporalSymmetryCheck: Sendable {
  package init() {}

  @discardableResult
  package func run(_ input: TemporalSymmetryCheckRequest) throws -> [TemporalSymmetryCheckOutcome] {
    let root = try RetainedFiles.projectRoot(input.projectRoot)
    let output = try RetainedFiles.outputDirectory(input.outputDirectory, beneath: root)
    let temporalOutcomes = try input.manifest.temporalCases.flatMap { temporalCase in
      let modelDirectory = try RetainedFiles.createDirectory(
        output.appendingPathComponent(temporalCase.id), beneath: output)
      let native: NativeModelRun
      do {
        native = try temporalConformanceRun(
          fairness: temporalCase.fairness, maximumStates: temporalCase.exploration.maximumStateLimit)
        guard Set(native.checks.properties.keys) == Set(temporalCase.expectedProperties.keys),
              (native.checks.deadlock != nil) == native.rendered.checksDeadlock else {
          throw EvidenceFormatError.invalidField(record: temporalCase.id, field: "expected property coverage")
        }
      } catch {
        return [try retainOutcome(caseID: temporalCase.id, outcome: .unavailable,
          diagnostic: "native-temporal-validation-unavailable: \(error)", in: modelDirectory, beneath: output)]
      }
      try GraphRunRecords.write(native.graph, to: modelDirectory.appendingPathComponent("swift-graph.jsonl"))
      try RetainedFiles.writeText(native.rendered.tlaBundle.tla, to: modelDirectory.appendingPathComponent("source-input"))
      let shared = Result {
        let toolchain = try ResolvedTLCToolchain(toolRoot: input.toolRoot, projectRoot: root, pin: input.referencePin)
        return try captureTemporalGraph(temporalCase: temporalCase, native: native,
          toolchain: toolchain, referencePin: input.referencePin, projectRoot: root, evidenceRoot: output)
      }
      let validation = try TLCPropertyCheck().captureAll(native, completeGraph: shared, source: .generated, in: modelDirectory)
      return try validation.checks.map { check, result in
        let comparison = try? result.get()
        let status = comparison?.status ?? .unavailable
        let expected: ValidationExpectation
        switch check {
        case .property(let name):
          guard let expectation = temporalCase.expectedProperties[name] else {
            throw EvidenceFormatError.invalidField(record: temporalCase.id, field: "unexpected check")
          }
          expected = expectation
        case .deadlock:
          expected = .satisfied
        }
        let matchesExpectation = comparison.map {
          expected.accepts($0.swiftResult) && expected.accepts($0.tlcResult)
        } ?? false
        let outcome: TemporalSymmetryOutcome = switch status {
        case .exact: matchesExpectation ? .exact : .difference
        case .propertyOutcomeDifference, .graphDifference: .difference
        case .unavailable: .unavailable
        }
        let caseID = "\(temporalCase.id)-\(check.artifactPath.replacingOccurrences(of: "/", with: "-"))"
        return try retainOutcome(caseID: caseID, outcome: outcome,
          diagnostic: "\(status.rawValue); expected \(expected.rawValue); expectation matched: \(matchesExpectation)",
          in: modelDirectory.appendingPathComponent(check.artifactPath), beneath: output)
      }
    }

    let symmetryOutcomes = try input.manifest.symmetryCases.map { symmetryCase in
      let observed: (outcome: TemporalSymmetryOutcome, diagnostic: String)
      do {
        let generated = try generatedSymmetryConformance(
          scope: symmetryCase.scope, maximumStates: symmetryCase.rawExploration.maximumStateLimit)
        let outcome = try captureSymmetry(
          generated: generated, symmetryCase: symmetryCase,
          toolRoot: input.toolRoot, referencePin: input.referencePin,
          projectRoot: root, evidenceRoot: output,
          outputDirectory: output.appendingPathComponent(symmetryCase.id, isDirectory: true))
        observed = (outcome, outcome == .exact ? "exact" : "symmetry-comparison-difference")
      } catch {
        observed = (
          .unavailable,
          "symmetry-validation-unavailable: \(String(describing: error))"
        )
      }
      return try retainOutcome(
        caseID: symmetryCase.id,
        outcome: observed.outcome,
        diagnostic: observed.diagnostic,
        in: output.appendingPathComponent(symmetryCase.id),
        beneath: output
      )
    }
    return temporalOutcomes + symmetryOutcomes
  }

  private func retainOutcome(
    caseID: String,
    outcome: TemporalSymmetryOutcome,
    diagnostic: String,
    in directory: URL,
    beneath outputDirectory: URL
  ) throws -> TemporalSymmetryCheckOutcome {
    let value = try TemporalSymmetryCheckOutcome(
      caseID: caseID,
      outcome: outcome,
      diagnostic: diagnostic
    )
    try RetainedFiles.createDirectory(directory, beneath: outputDirectory)
    try RetainedFiles.writeJSON(
      ["caseID": value.caseID, "outcome": value.outcome.rawValue, "diagnostic": value.diagnostic],
      to: directory.appendingPathComponent("case-outcome.json")
    )
    return value
  }

  private func captureTemporalGraph(
    temporalCase: TemporalCase, native: NativeModelRun, toolchain: ResolvedTLCToolchain,
    referencePin: TLCReferencePin, projectRoot: URL, evidenceRoot: URL
  ) throws -> TLCProcessCapture {
    let bundle = try native.rendered.tlaBundle(checking: [], checkDeadlock: false)
    let request = try temporalRequest(temporalCase: temporalCase, bundle: bundle,
      invocation: .finiteGraph, toolchain: toolchain, referencePin: referencePin,
      projectRoot: projectRoot, evidenceRoot: evidenceRoot)
    let directory = evidenceRoot.appendingPathComponent(temporalCase.id).appendingPathComponent("complete-graph")
    let capture = try TLCPropertyCheck().captureGraph(native, request: request, source: .generated, in: directory)
    guard capture.outcome == .completed, capture.graph.isComparable else {
      throw TLCPropertyCheckError.incompleteGraph
    }
    try GraphRunRecords.write(capture.graph, to: directory.appendingPathComponent("tlc-graph.jsonl"))
    return capture
  }

  private func temporalRequest(
    temporalCase: TemporalCase, bundle: TLAModuleBundle, invocation: TLCInvocationKind,
    toolchain: ResolvedTLCToolchain, referencePin: TLCReferencePin,
    projectRoot: URL, evidenceRoot: URL
  ) throws -> TLCProcessRequest {
    let work = evidenceRoot.appendingPathComponent("work").appendingPathComponent(temporalCase.id)
    try RetainedFiles.createDirectory(work, beneath: projectRoot)
    let launch = try FiniteGraphCase(id: temporalCase.id, exploration: temporalCase.exploration,
      moduleSHA256: SHA256.hex(Data(bundle.tla.utf8)), cfgSHA256: SHA256.hex(Data(bundle.cfg.utf8)),
      arguments: ["-workers", "1", "-fp", "1"], environment: [:], pin: referencePin)
    return TLCProcessRequest(
      javaExecutable: toolchain.java, jar: toolchain.jar, bridgeJar: toolchain.bridgeJar,
      bundle: bundle, graphEvents: work.appendingPathComponent("events.jsonl"),
      traceOutput: work.appendingPathComponent("counterexample.json"), workingDirectory: work,
      finiteGraphCase: launch, runID: UUID(), invocation: invocation, referenceArtifacts: toolchain.artifacts)
  }

  private func captureSymmetry(
    generated: GeneratedSymmetryConformance,
    symmetryCase: SymmetryCase,
    toolRoot: URL,
    referencePin: TLCReferencePin,
    projectRoot: URL,
    evidenceRoot: URL,
    outputDirectory: URL
  ) throws -> TemporalSymmetryOutcome {
    let scope = symmetryCase.scope
    guard generated.members.count == scope else {
      throw EvidenceFormatError.invalidField(
        record: symmetryCase.id, field: "symmetric collection")
    }
    let generators = try symmetryGenerators(members: generated.members)
    let rendered = generated.native.rendered
    guard rendered.checkNames.isEmpty, rendered.checksDeadlock else {
      throw EvidenceFormatError.invalidField(record: symmetryCase.id, field: "symmetry check coverage")
    }
    let result = try compareSymmetryWithTLC(
      caseID: symmetryCase.id, native: generated.native, generators: generators,
      rawExploration: symmetryCase.rawExploration, reducedExploration: symmetryCase.reducedExploration,
      toolRoot: toolRoot, referencePin: referencePin, projectRoot: projectRoot,
      evidenceRoot: evidenceRoot)
    switch result {
    case .exact(let comparison):
      try RetainedFiles.writeCanonical(
        comparison, to: outputDirectory.appendingPathComponent("symmetry-orbit-comparison.json"))
      return .exact
    case .difference(let differences):
      try RetainedFiles.writeCanonical(
        differences, to: outputDirectory.appendingPathComponent("symmetry-differences.json"))
      return .difference
    }
  }

  /// Explores `native`'s rendered specification with TLC twice, unreduced and with its declared symmetry,
  /// and compares the reduced graph's representatives and quotient transitions with the unreduced native
  /// graph under `generators`. The graphs are retained in `evidenceRoot`, in a directory named for the case.
  package func compareSymmetryWithTLC(
    caseID: String,
    native: NativeModelRun,
    generators: [SymmetryPermutation],
    rawExploration: FiniteExplorationConfiguration,
    reducedExploration: FiniteExplorationConfiguration,
    toolRoot: URL,
    referencePin: TLCReferencePin,
    projectRoot: URL,
    evidenceRoot: URL
  ) throws -> SymmetryOrbitComparisonResult {
    let outputDirectory = evidenceRoot.appendingPathComponent(caseID, isDirectory: true)
    let swiftRaw = try checkedSymmetryGraph(native)
    let toolchain = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: projectRoot, pin: referencePin)
    try RetainedFiles.createDirectory(outputDirectory, beneath: projectRoot)
    let rawRunID = UUID()
    let reducedRunID = UUID()
    let rendered = native.rendered
    let rawBundle = try rendered.tlaBundle(checking: [], checkDeadlock: false,
      symmetryReduction: rawExploration.symmetryReduction)
    let reducedBundle = try rendered.tlaBundle(checking: [], checkDeadlock: false,
      symmetryReduction: reducedExploration.symmetryReduction)
    let renderedActions = rendered.actions
    let work = evidenceRoot.appendingPathComponent("work", isDirectory: true).appendingPathComponent(caseID, isDirectory: true)
    try RetainedFiles.createDirectory(work, beneath: projectRoot)
    let rawCase = try makeFiniteGraphCase(
      id: caseID, exploration: rawExploration,
      bundle: rawBundle, pin: referencePin, renderedActions: renderedActions,
      symmetryGenerators: [])
    let reducedCase = try makeFiniteGraphCase(
      id: caseID, exploration: reducedExploration,
      bundle: reducedBundle, pin: referencePin, renderedActions: renderedActions,
      symmetryGenerators: generators)
    let rawRequest = try request(
      toolchain: toolchain, bundle: rawBundle, work: work.appendingPathComponent("raw"),
      finiteGraphCase: rawCase, runID: rawRunID,
      projectRoot: projectRoot)
    let reducedRequest = try request(
      toolchain: toolchain, bundle: reducedBundle, work: work.appendingPathComponent("reduced"),
      finiteGraphCase: reducedCase, runID: reducedRunID,
      projectRoot: projectRoot)
    let rawTLC = try captureSymmetryGraph(rawRequest,
      checking: rendered.tlaBundle(symmetryReduction: rawExploration.symmetryReduction),
      in: outputDirectory.appendingPathComponent("tlc-raw", isDirectory: true))
    let reducedTLC = try captureSymmetryGraph(reducedRequest,
      checking: rendered.tlaBundle(symmetryReduction: reducedExploration.symmetryReduction),
      in: outputDirectory.appendingPathComponent("tlc-reduced", isDirectory: true))
    guard case .enabled(let maximumPermutationCount) = reducedExploration.symmetryReduction else {
      throw EvidenceFormatError.invalidField(
        record: caseID, field: "reduced symmetry policy")
    }
    let rawSwiftURL = outputDirectory.appendingPathComponent("swift-raw-graph.jsonl")
    let rawTLCURL = outputDirectory.appendingPathComponent("tlc-raw-graph.jsonl")
    let reducedTLCURL = outputDirectory.appendingPathComponent("tlc-reduced-graph.jsonl")
    try GraphRunRecords.write(swiftRaw, to: rawSwiftURL)
    try GraphRunRecords.write(rawTLC, to: rawTLCURL)
    try GraphRunRecords.write(reducedTLC, to: reducedTLCURL)
    let input = try SymmetryOrbitComparisonInput(
      caseID: caseID,
      swiftRaw: swiftRaw,
      tlcRaw: rawTLC,
      tlcReduced: reducedTLC,
      renderedActions: renderedActions,
      permutations: generators,
      maximumPermutationCount: maximumPermutationCount
    )
    return try compareSymmetryOrbits(input)
  }

  package func checkedSymmetryGraph(_ native: NativeModelRun) throws -> GraphRun {
    guard native.graph.isComplete, !native.graph.usesView, native.checks.properties.isEmpty,
          let deadlock = native.checks.deadlock else {
      throw EvidenceFormatError.invalidField(record: "symmetry", field: "native graph or deadlock check")
    }
    let outcome: GraphRunOutcome
    let trace: GraphTrace?
    switch deadlock {
    case .satisfied:
      outcome = .noViolation
      trace = nil
    case .violated(let witness):
      guard let final = witness.steps.last else { throw GraphRunError.emptyTrace }
      outcome = .deadlock(final.state)
      trace = witness
    case .unavailable, .vacuous, .reached, .unreachable:
      throw EvidenceFormatError.invalidField(record: "symmetry", field: "native deadlock verdict")
    }
    return try GraphRun(isComplete: true, graph: native.graph.graph,
      observableActions: native.graph.observableActions, outcome: outcome, trace: trace)
  }

  package func captureSymmetryGraph(
    _ request: TLCProcessRequest, checking bundle: TLAModuleBundle, in output: URL,
    processAdapter: TLCProcessAdapter = TLCProcessAdapter()
  ) throws -> GraphRun {
    let capture = try processAdapter.capture(request, retainingIn: output)
    guard capture.outcome == .completed, capture.graph.isComparable else {
      throw TLCPropertyCheckError.incompleteGraph
    }
    let work = try RetainedFiles.createDirectory(request.workingDirectory.appendingPathComponent("deadlock"),
      beneath: request.workingDirectory)
    let checked = try request.selecting(bundle: bundle, work: work,
      runID: UUID(), invocation: .propertyCheck)
    let checkOutput = output.appendingPathComponent("deadlock")
    let outcome = try processAdapter.run(checked, retainingIn: checkOutput)
    let result = try TLCPropertyCheck().propertyResult(check: .deadlock, outcome: outcome,
      graph: capture.graph, renderedActions: request.finiteGraphCase.renderedActions, outputDirectory: checkOutput)
    try RetainedFiles.writeCanonical(result, to: output.appendingPathComponent("deadlock-result.json"))
    let graphOutcome: GraphRunOutcome
    let trace: GraphTrace?
    switch result {
    case .satisfied:
      graphOutcome = .noViolation
      trace = nil
    case .violated(let witness):
      guard let final = witness.steps.last else { throw GraphRunError.emptyTrace }
      graphOutcome = .deadlock(final.state)
      trace = witness
    case .unavailable, .vacuous, .reached, .unreachable:
      throw TLCPropertyCheckError.incompleteGraph
    }
    return try GraphRun(isComplete: true, graph: capture.graph.graph,
      observableActions: capture.graph.observableActions, outcome: graphOutcome, trace: trace)
  }

}

package struct GeneratedSymmetryConformance: Sendable {
  package let native: NativeModelRun
  package let members: [TLAValue]
}

package func generatedSymmetryConformance(scope: Int, maximumStates: Int) throws -> GeneratedSymmetryConformance {
  func run<Machine: StateMachine>(
    _ initial: [Machine], rendered: RenderedSpecification, members: [TLAValue]
  ) throws -> GeneratedSymmetryConformance {
    let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: maximumStates)
    return GeneratedSymmetryConformance(
      native: try NativeModelRun(graph, rendered: rendered, checkingDeadlock: true),
      members: members)
  }

  let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Sources/UpstreamParity/ValidationModels/SymmetryConformanceModels.swift")
  switch scope {
  case 2:
    return try run(SymmetryConformanceScope2.Machine.initialMachines(), rendered: CompiledModel(contentsOf: source, declarationNamed: "SymmetryConformanceScope2").render(),
      members: SymmetryConformanceScope2.Member.all.map(\.tlaValue))
  case 3:
    return try run(SymmetryConformanceScope3.Machine.initialMachines(), rendered: CompiledModel(contentsOf: source, declarationNamed: "SymmetryConformanceScope3").render(),
      members: SymmetryConformanceScope3.Member.all.map(\.tlaValue))
  case 4:
    return try run(SymmetryConformanceScope4.Machine.initialMachines(), rendered: CompiledModel(contentsOf: source, declarationNamed: "SymmetryConformanceScope4").render(),
      members: SymmetryConformanceScope4.Member.all.map(\.tlaValue))
  case 5:
    return try run(SymmetryConformanceScope5.Machine.initialMachines(), rendered: CompiledModel(contentsOf: source, declarationNamed: "SymmetryConformanceScope5").render(),
      members: SymmetryConformanceScope5.Member.all.map(\.tlaValue))
  default:
    throw EvidenceFormatError.invalidField(record: "symmetry", field: "unsupported scope \(scope)")
  }
}

extension TemporalSymmetryCheck {
  private func makeFiniteGraphCase(
    id: String,
    exploration: FiniteExplorationConfiguration,
    bundle: TLAModuleBundle,
    pin: TLCReferencePin,
    renderedActions: [RenderedAction],
    symmetryGenerators: [SymmetryPermutation]
  ) throws -> FiniteGraphCase {
    let arguments = ["-workers", "1", "-fp", "1"]
    guard let configuration = bundle.root.cfg else {
      throw EvidenceFormatError.invalidField(record: id, field: "TLC configuration")
    }
    return try FiniteGraphCase(
      id: id, exploration: exploration,
      moduleSHA256: SHA256.hex(Data(bundle.root.tla.utf8)), cfgSHA256: SHA256.hex(Data(configuration.utf8)),
      arguments: arguments, environment: [:], pin: pin, renderedActions: renderedActions,
      symmetryGenerators: symmetryGenerators)
  }

  private func request(
    toolchain: ResolvedTLCToolchain,
    bundle: TLAModuleBundle,
    work: URL,
    finiteGraphCase: FiniteGraphCase,
    runID: UUID,
    projectRoot: URL
  ) throws -> TLCProcessRequest {
    try RetainedFiles.createDirectory(work, beneath: projectRoot)
    return TLCProcessRequest(
      javaExecutable: toolchain.java, jar: toolchain.jar, bridgeJar: toolchain.bridgeJar,
      bundle: bundle,
      graphEvents: work.appendingPathComponent("events.jsonl"), traceOutput: work.appendingPathComponent("counterexample.json"),
      workingDirectory: work,
      finiteGraphCase: finiteGraphCase,
      runID: runID,
      invocation: .finiteGraph,
      referenceArtifacts: toolchain.artifacts)
  }

  private func symmetryGenerators(members: [TLAValue]) throws -> [SymmetryPermutation] {
    let names = try members.map { member in
      guard case .constant(let name) = member else {
        throw EvidenceFormatError.invalidField(
          record: "symmetric collection", field: "member")
      }
      return name
    }
    guard names.isEmpty == false else {
      throw EvidenceFormatError.invalidField(
        record: "symmetric collection", field: "members")
    }
    var permutations = [try SymmetryPermutation(constantMapping: Dictionary(uniqueKeysWithValues: names.map { ($0, $0) }))]
    for index in names.indices.dropFirst() {
      var mapping = Dictionary(uniqueKeysWithValues: names.map { ($0, $0) })
      mapping[names[0]] = names[index]
      mapping[names[index]] = names[0]
      permutations.append(try SymmetryPermutation(constantMapping: mapping))
    }
    return permutations
  }


}
