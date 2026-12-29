#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import SwiftTLA

package enum TLCInvocationKind: Equatable, Sendable {
  case finiteGraph
  case propertyCheck
}

package enum TLCExecutionOutcome: Equatable, Sendable {
  case completed
  case assumptionViolation
  case deadlock
  case safetyViolation
  case livenessViolation
  case temporalTautology
  case assertionViolation
  case integerRepresentationLimit(expression: String, exitStatus: Int32)
  case failed(exitStatus: Int32)

  package var isToolFailure: Bool {
    switch self {
    case .integerRepresentationLimit, .failed:
      true
    case .completed, .assumptionViolation, .deadlock, .safetyViolation, .livenessViolation,
         .temporalTautology, .assertionViolation:
      false
    }
  }

  init(process: TLCProcessResult, invocation: TLCInvocationKind) {
    let exitStatus = process.status
    // The pinned TLC maps EC.TLC_LIVE_FORMULA_TAUTOLOGY (2253) to status 77.
    // This proves a temporal claim, not completion of state-space exploration.
    if exitStatus == 77, process.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let errors = process.stdout.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Error:") }
      if errors == ["Error: Temporal formula is a tautology (its negation is unsatisfiable)."] {
        self = .temporalTautology
        return
      }
    }
    switch (exitStatus, invocation) {
    case (0, _): self = .completed
    case (10, _): self = .assumptionViolation
    case (11, _): self = .deadlock
    case (12, _): self = .safetyViolation
    case (13, .propertyCheck):
      let errors = process.stdout.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Error:") }
      // TLC uses status 13 for both temporal and finite action-property failures.
      if errors.count == 2,
         errors[0].hasPrefix("Error: Action property "), errors[0].hasSuffix(" is violated."),
         errors[1] == "Error: The behavior up to this point is:",
         process.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        self = .safetyViolation
      } else {
        self = .livenessViolation
      }
    case (14, _): self = .assertionViolation
    default:
      if [75, 76, 77, 255].contains(exitStatus), let expression = Self.integerOverflow(in: process.stdout) {
        self = .integerRepresentationLimit(expression: expression, exitStatus: exitStatus)
      } else {
        self = .failed(exitStatus: exitStatus)
      }
    }
  }

  private static func integerOverflow(in output: String) -> String? {
    // The pinned TLC emits EC.TLC_MODULE_OVERFLOW with the attempted integer expression.
    let prefix = "Error: Overflow when computing "
    let expressions = output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
      guard line.hasPrefix(prefix) else { return nil }
      return String(line.dropFirst(prefix.count))
    }
    guard expressions.count == 1, let expression = expressions.first,
          expression == "--2147483648" || expression.range(
              of: #"^-?[0-9]+(?:[+*^\-]| \\div )-?[0-9]+$"#, options: .regularExpression) != nil
    else { return nil }
    return expression
  }

}

package struct TLCProcessExecutionFailure: Equatable, Sendable {
  package let message: String
  package let partialStdout: String?
  package let partialStderr: String?

  package init(_ error: Error) {
    if case TLCProcessError.timedOut(let stdout, let stderr) = error {
      message = String(describing: error)
      partialStdout = stdout
      partialStderr = stderr
    } else {
      message = String(describing: error)
      partialStdout = nil
      partialStderr = nil
    }
  }
}

/// A rendered source dependency required by an emitted TLC module bundle was absent.
///
/// TLA+ reports this only after TLC starts. SwiftTLA validates it before launch
/// so a user sees the importing source line and the missing file directly.
package enum TLCModuleBundleError: Error, Equatable, Sendable {
  case unreadableModule(path: String, reason: String)
  case invalidDeclaredClosure(TLAModuleBundleIntegrityError)
  case missingImportedModule(
    module: String,
    importedBy: String,
    line: Int,
    expectedFile: String
  )
}

package enum TLCProcessError: Error, Equatable, Sendable {
  case timedOut(partialStdout: String, partialStderr: String)
  case failedToStart(String)
  case invalidModuleBundle(TLCModuleBundleError)
  case unsupportedNonASCIIInput(file: String, line: Int)
}

package struct PinnedTLCModuleJar: Equatable, Sendable {
  package let url: URL
  package let sha256: String

  package init(url: URL, sha256: String) throws {
    guard TLCReferencePin.isSHA256(sha256) else {
      throw FiniteGraphCaseError.invalidSHA256(field: "supplemental TLC module JAR")
    }
    self.url = url
    self.sha256 = sha256
  }

  package func validate() throws {
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw FiniteGraphCaseError.missingArtifact("supplemental TLC module JAR")
    }
    guard SHA256.hex(try Data(contentsOf: url)) == sha256 else {
      throw FiniteGraphCaseError.pinMismatch("supplemental TLC module JAR")
    }
  }
}

package struct TLCProcessRequest: Equatable, Sendable {
  package let javaExecutable: URL
  package let jar: URL
  package let bridgeJar: URL
  package let supplementalJar: PinnedTLCModuleJar?
  /// The only TLA+ sources that this TLC invocation may receive.
  package let bundle: TLAModuleBundle
  package let graphEvents: URL
  package let traceOutput: URL
  package let evaluationOutput: URL?
  package let workingDirectory: URL
  package let finiteGraphCase: FiniteGraphCase
  package let runID: UUID
  package let timeout: TimeInterval
  package let invocation: TLCInvocationKind
  package let referenceArtifacts: TLCReferenceArtifacts?

  package init(
    javaExecutable: URL,
    jar: URL,
    bridgeJar: URL,
    supplementalJar: PinnedTLCModuleJar? = nil,
    bundle: TLAModuleBundle,
    graphEvents: URL,
    traceOutput: URL,
    evaluationOutput: URL? = nil,
    workingDirectory: URL,
    finiteGraphCase: FiniteGraphCase,
    runID: UUID,
    timeout: TimeInterval = 60,
    invocation: TLCInvocationKind,
    referenceArtifacts: TLCReferenceArtifacts? = nil
  ) {
    self.javaExecutable = javaExecutable
    self.jar = jar
    self.bridgeJar = bridgeJar
    self.supplementalJar = supplementalJar
    self.bundle = bundle
    self.graphEvents = graphEvents
    self.traceOutput = traceOutput
    self.evaluationOutput = evaluationOutput
    self.workingDirectory = workingDirectory
    self.finiteGraphCase = finiteGraphCase
    self.runID = runID
    self.timeout = timeout
    self.invocation = invocation
    self.referenceArtifacts = referenceArtifacts
  }

  package var caseID: String { finiteGraphCase.id }
  package var classpath: String {
    ([jar, bridgeJar] + (supplementalJar.map { [$0.url] } ?? [])).map(\.path).joined(separator: ":")
  }
  package var protectedToolInputs: [URL] {
    [javaExecutable, jar, bridgeJar] + (supplementalJar.map { [$0.url] } ?? [])
  }

  package var effectiveEnvironment: [String: String] { finiteGraphCase.environment }
  package var moduleFileName: String { "\(bundle.root.name).tla" }
  package var configurationFileName: String { "\(bundle.root.name).cfg" }

  package var launchArguments: [String] {
    return commandArguments(
      module: inputDirectory.appendingPathComponent(moduleFileName),
      configuration: inputDirectory.appendingPathComponent(configurationFileName))
  }

  fileprivate var inputDirectory: URL {
    workingDirectory.appendingPathComponent(
      "input-\(runID.uuidString.lowercased())", isDirectory: true)
  }

  private func commandArguments(
    module: URL,
    configuration: URL
  ) -> [String] {
    let stringEncodingOptions = bundle.usesFormalStringEncoding
      ? ["-Dswifttla.tlc.string-encoding=utf8-v1"] : []
    let integerEncodingOptions = bundle.usesConfiguredInt64
      ? ["-Dswifttla.tlc.integer-encoding=int64-v1"] : []
    // Exported Int64 division is long division, one TLC call per quotient bit. Evaluating Int.min / 1 nests about
    // 64 of them and takes about 1.5 MB of Java stack, past the JVM's 1 MB default. A probe module that extends an
    // exported model divides the same way, so every run gets the larger stack.
    let stackOptions = ["-Xss16m"]
    let compositionOptions = bundle.usesActionComposition ? ["-Dtlc2.tool.impl.Tool.cdot=true"] : []
    let graphOptions = invocation == .finiteGraph ? [
      "-Dswifttla.tlc.graph.path=\(graphEvents.path)",
      "-Dswifttla.tlc.graph.run-id=\(runID.uuidString.lowercased())",
      "-Dswifttla.tlc.graph.case-id=\(caseID)"
    ] + (graphEvents.pathExtension == "gz" ? ["-Dswifttla.tlc.graph.compact-gzip=true"] : []) : []
    let graphDump = invocation == .finiteGraph
      ? ["-dump", "class,org.swifttla.conformance.LosslessStateWriter"] : []
    let evaluationOptions = evaluationOutput.map {
      ["-Dswifttla.tlc.evaluation.path=\($0.path)"]
    } ?? []
    let mainClass = evaluationOutput == nil
      ? "tlc2.TLC" : "org.swifttla.conformance.TLCEvaluationOutput"
    let argumentGroups: [[String]] = [
      stackOptions,
      compositionOptions,
      stringEncodingOptions,
      integerEncodingOptions,
      graphOptions,
      evaluationOptions,
      ["-cp", classpath, mainClass],
      graphDump,
      ["-dumpTrace", "json", traceOutput.path],
      finiteGraphCase.arguments,
      ["-config", configuration.path, module.path]
    ]
    return argumentGroups.flatMap { $0 }
  }

  package func validateLaunchBinding(module: URL, configuration: URL) throws {
    try finiteGraphCase.validateLaunch(module: module, configuration: configuration)
  }

  /// Validates the declared module closure before TLC launch.
  package func validateDeclaredBundle() throws {
    do {
      try bundle.validateDeclaredClosure()
    } catch {
      if let error = error as? TLAModuleBundleIntegrityError {
        throw TLCProcessError.invalidModuleBundle(.invalidDeclaredClosure(error))
      }
      throw TLCProcessError.invalidModuleBundle(.unreadableModule(
        path: bundle.root.name + ".tla", reason: redactingSecrets(in: error.localizedDescription)
      ))
    }
    try Self.validateASCIIInput(bundle)
  }

  package static func validateASCIIInput(_ bundle: TLAModuleBundle) throws {
    // TLC fingerprints can merge distinct non-ASCII strings before any graph writer sees them.
    let inputs = bundle.files.map { ("\($0.name).tla", $0.tla) }
      + (bundle.root.cfg.map { [("\(bundle.root.name).cfg", $0)] } ?? [])
    for (file, source) in inputs {
      let bytes = Array(source.utf8)
      var index = 0
      var line = 1
      var blockDepth = 0
      var inLineComment = false
      var inString = false
      while index < bytes.count {
        let byte = bytes[index]
        let next = index + 1 < bytes.count ? bytes[index + 1] : 0
        if byte == 10 { line += 1 }
        if inLineComment {
          if byte == 10 { inLineComment = false }
        } else if blockDepth > 0 {
          if byte == 40 && next == 42 {
            blockDepth += 1
            index += 1
          } else if byte == 42 && next == 41 {
            blockDepth -= 1
            index += 1
          }
        } else if inString {
          if byte >= 128 { throw TLCProcessError.unsupportedNonASCIIInput(file: file, line: line) }
          if byte == 92 && index + 1 < bytes.count {
            index += 1
            if bytes[index] >= 128 { throw TLCProcessError.unsupportedNonASCIIInput(file: file, line: line) }
          } else if byte == 34 {
            inString = false
          }
        } else if byte == 92 && next == 42 {
          inLineComment = true
          index += 1
        } else if byte == 40 && next == 42 {
          blockDepth = 1
          index += 1
        } else if byte == 34 {
          inString = true
        } else if byte >= 128 {
          throw TLCProcessError.unsupportedNonASCIIInput(file: file, line: line)
        }
        index += 1
      }
    }
  }

  /// Writes exactly the declared bundle to a fresh directory for one TLC invocation.
  /// Nothing else in the source checkout can become an accidental TLC import.
  package func stageDeclaredBundle() throws -> (module: URL, configuration: URL) {
    guard let cfg = bundle.root.cfg else {
      throw TLCProcessError.invalidModuleBundle(.unreadableModule(
        path: bundle.root.name + ".cfg", reason: "the declared root has no TLC configuration"
      ))
    }
    try validateDeclaredBundle()
    let input = inputDirectory
    guard !FileManager.default.fileExists(atPath: input.path) else {
      throw TLCProcessError.invalidModuleBundle(.unreadableModule(
        path: input.path, reason: "the declared TLC input directory already exists"
      ))
    }
    do {
      try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
      for file in bundle.files {
        try Data(file.tla.utf8).write(
          to: input.appendingPathComponent("\(file.name).tla"), options: .atomic)
      }
      try Data(cfg.utf8).write(
        to: input.appendingPathComponent("\(bundle.root.name).cfg"), options: .atomic)
      return (
        input.appendingPathComponent("\(bundle.root.name).tla"),
        input.appendingPathComponent("\(bundle.root.name).cfg")
      )
    } catch {
      try? FileManager.default.removeItem(at: input)
      throw TLCProcessError.invalidModuleBundle(.unreadableModule(
        path: input.path, reason: redactingSecrets(in: error.localizedDescription)
      ))
    }
  }

  /// Reads an explicitly declared root, configuration, and complete import closure.
  /// The dependency edges define the bundle staged for TLC.
  package static func declaredBundle(
    root: URL,
    configuration: URL,
    imports: [URL] = [],
    dependencies: [TLAModuleBundle.ModuleDependency] = []
  ) throws -> TLAModuleBundle {
    let rootFile = TLAModuleFile(
      name: root.deletingPathExtension().lastPathComponent,
      tla: try readUTF8(root),
      cfg: try readUTF8(configuration)
    )
    let importedFiles = try imports.map { url in
      let module = url.deletingPathExtension().lastPathComponent
      guard FileManager.default.fileExists(atPath: url.path) else {
        let importer = dependencies.first(where: {
          $0.importedModule == module
        })?.importingModule ?? root.deletingPathExtension().lastPathComponent
        throw TLCProcessError.invalidModuleBundle(.missingImportedModule(
          module: module,
          importedBy: "\(importer).tla",
          line: 0,
          expectedFile: url.path
        ))
      }
      return TLAModuleFile(name: module, tla: try readUTF8(url))
    }
    return TLAModuleBundle.external(
      root: rootFile,
      imports: importedFiles,
      dependencies: dependencies
    )
  }

  private static func readUTF8(_ url: URL) throws -> String {
    do {
      return try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw TLCProcessError.invalidModuleBundle(.unreadableModule(
        path: url.path, reason: redactingSecrets(in: error.localizedDescription)
      ))
    }
  }

  package func validateReferenceBinding(artifacts: TLCReferenceArtifacts) throws {
    guard sameFile(jar, artifacts.jar) else {
      throw FiniteGraphCaseError.pinMismatch("execution TLC JAR")
    }
    guard sameFile(bridgeJar, artifacts.bridgeBinary) else {
      throw FiniteGraphCaseError.pinMismatch("execution bridge JAR")
    }
    try supplementalJar?.validate()
  }

  private func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
    lhs.resolvingSymlinksInPath().standardizedFileURL
      == rhs.resolvingSymlinksInPath().standardizedFileURL
  }

}

package struct TLCProcessResult: Equatable, Sendable {
  package let status: Int32
  package let stdout: String
  package let stderr: String

  package init(status: Int32, stdout: String, stderr: String) {
    self.status = status
    self.stdout = stdout
    self.stderr = stderr
  }
}

package protocol TLCProcessExecuting: Sendable {
  func execute(_ request: TLCProcessRequest) throws -> TLCProcessResult
}

package struct SystemTLCProcessExecutor: TLCProcessExecuting {
  package init() {}

  package func execute(_ request: TLCProcessRequest) throws -> TLCProcessResult {
    let input = try request.stageDeclaredBundle()
    try request.validateLaunchBinding(module: input.module, configuration: input.configuration)
    guard let artifacts = request.referenceArtifacts else {
      throw FiniteGraphCaseError.missingArtifact("reference artifacts")
    }
    try request.validateReferenceBinding(artifacts: artifacts)
    let pin = request.finiteGraphCase.pin
    try pin.validate(
      TLCReferenceInspector.inspect(
        artifacts: artifacts, javaExecutable: request.javaExecutable,
        directory: request.workingDirectory
      ))
    let process = try executeProcess(
      executable: request.javaExecutable,
      arguments: request.launchArguments,
      directory: request.workingDirectory,
      timeout: request.timeout,
      environment: request.effectiveEnvironment
    )
    try request.finiteGraphCase.pin.validateReportedTLCBanner(process.stdout + "\n" + process.stderr)
    return process
  }
}

package struct TLCProcessCapture: Sendable {
  package let transitionCallbacks: Int
  package let request: TLCProcessRequest
  package let outcome: TLCExecutionOutcome
  package let graph: GraphRun
  package var unavailableCheckBundle: TLAModuleBundle?

  package init(reading request: TLCProcessRequest, outcome: TLCExecutionOutcome, retainedIn directory: URL) throws {
    let generated: Bool
    if case .compiled = request.bundle.provenance { generated = true } else { generated = false }
    let reader = TLCGraphReader(finiteGraphCase: request.finiteGraphCase,
      decodesFormalStrings: request.bundle.usesFormalStringEncoding,
      decodesConfiguredInt64: request.bundle.usesConfiguredInt64, generated: generated)
    let stream = try reader.parse(contentsOf: directory.appendingPathComponent("graph-events.jsonl"))
    guard stream.runID == request.runID else {
      throw TLCGraphEventError.invalidRecord(line: 1, reason: "run ID")
    }
    self.request = request
    self.outcome = outcome
    self.transitionCallbacks = stream.transitionCallbacks
    self.graph = try reader.makeGraphRun(stream, outcome: outcome)
  }
}

package struct TLCProcessAdapter: Sendable {
  private let executor: any TLCProcessExecuting

  package init(executor: any TLCProcessExecuting = SystemTLCProcessExecutor()) {
    self.executor = executor
  }

  package func capture(
    _ request: TLCProcessRequest,
    retainingIn directory: URL
  ) throws -> TLCProcessCapture {
    let outcome = try run(request, retainingIn: directory)
    return try TLCProcessCapture(reading: request, outcome: outcome, retainedIn: directory)
  }

  package func run(
    _ request: TLCProcessRequest,
    retainingIn directory: URL
  ) throws -> TLCExecutionOutcome {
    try RetainedFiles.createDirectory(directory, beneath: directory.deletingLastPathComponent())
    try validateEvaluationOutput(for: request, retainingIn: directory)
    try clearTraceOutput(for: request, retainingIn: directory)
    let process: TLCProcessResult
    do {
      process = try executor.execute(request)
    } catch {
      try retain(request, failure: TLCProcessExecutionFailure(error), in: directory)
      throw error
    }
    try retain(request, process: process, in: directory)
    return TLCExecutionOutcome(process: process, invocation: request.invocation)
  }

  private func validateEvaluationOutput(
    for request: TLCProcessRequest, retainingIn directory: URL
  ) throws {
    guard let target = request.evaluationOutput else { return }
    let root = request.workingDirectory.resolvingSymlinksInPath().standardizedFileURL
    let resolved = try RetainedFiles.resolve(target, beneath: root)
    let retained = directory.resolvingSymlinksInPath().standardizedFileURL
    let input = request.inputDirectory.resolvingSymlinksInPath().standardizedFileURL
    let protected = (request.protectedToolInputs + [request.graphEvents, request.traceOutput])
      .map { $0.resolvingSymlinksInPath().standardizedFileURL }
    guard request.invocation == .propertyCheck, resolved != root,
          resolved != retained, !resolved.path.hasPrefix(retained.path + "/"),
          resolved != input, !resolved.path.hasPrefix(input.path + "/"),
          !protected.contains(resolved),
          !FileManager.default.fileExists(atPath: target.path) else {
      throw EvidenceFormatError.invalidField(record: target.path,
          field: "evaluation output must be a new property-check working file")
    }
  }

  private func clearTraceOutput(for request: TLCProcessRequest, retainingIn directory: URL) throws {
    let root = request.workingDirectory.resolvingSymlinksInPath().standardizedFileURL
    let trace = try RetainedFiles.resolve(request.traceOutput, beneath: root)
    let retained = directory.resolvingSymlinksInPath().standardizedFileURL
    let protected = (request.protectedToolInputs + [request.graphEvents])
      .map { $0.resolvingSymlinksInPath().standardizedFileURL }
    guard trace != root, trace != retained, !trace.path.hasPrefix(retained.path + "/"),
          !protected.contains(trace) else {
      throw EvidenceFormatError.invalidField(record: request.traceOutput.path, field: "trace output aliases an input or retained output")
    }
    if (try? FileManager.default.destinationOfSymbolicLink(atPath: request.traceOutput.path)) != nil {
      throw EvidenceFormatError.invalidField(record: request.traceOutput.path, field: "trace output is a symbolic link")
    }
    guard FileManager.default.fileExists(atPath: request.traceOutput.path) else { return }
    let values = try request.traceOutput.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true else {
      throw EvidenceFormatError.invalidField(record: request.traceOutput.path, field: "trace output must be a regular file")
    }
    try FileManager.default.removeItem(at: trace)
  }

  private func retain(
    _ request: TLCProcessRequest,
    process: TLCProcessResult? = nil,
    failure: TLCProcessExecutionFailure? = nil,
    in directory: URL
  ) throws {
    var toolPin = pinJSON(request.finiteGraphCase.pin)
    if let supplementalJar = request.supplementalJar {
      toolPin["supplementalJarSHA256"] = supplementalJar.sha256
    }
    let record: [String: Any] = [
      "caseID": request.caseID,
      "runID": request.runID.uuidString.lowercased(),
      "timeout": request.timeout,
      "inputs": bundleInputJSON(request.bundle),
      "configuration": request.bundle.cfg,
      "toolPin": toolPin,
      "invocation": invocationJSON(request: request, process: process, failure: failure)
    ]
    try RetainedFiles.writeJSON(record, to: directory.appendingPathComponent("tlc-process.json"))
    let logs = try RetainedFiles.createDirectory(directory.appendingPathComponent("logs"), beneath: directory)
    if let stdout = process?.stdout ?? failure?.partialStdout {
      try RetainedFiles.writeText(redactingSecrets(in: stdout), to: logs.appendingPathComponent("tlc.stdout.log"))
    }
    if let stderr = process?.stderr ?? failure?.partialStderr {
      try RetainedFiles.writeText(redactingSecrets(in: stderr), to: logs.appendingPathComponent("tlc.stderr.log"))
    }
    if let failure {
      try RetainedFiles.writeText(redactingSecrets(in: failure.message), to: logs.appendingPathComponent("tlc.failure.log"))
    }
    let graphName = if request.graphEvents.lastPathComponent.hasSuffix(".bin.gz") {
      "graph-events.bin.gz"
    } else {
      switch request.graphEvents.pathExtension {
      case "bin": "graph-events.bin"
      case "gz": "graph-events.jsonl.gz"
      default: "graph-events.jsonl"
      }
    }
    let graphFiles = request.invocation == .finiteGraph ? [(request.graphEvents, graphName)] : []
    let evaluationFiles = request.evaluationOutput.map { [($0, "tlc-evaluation.bin")] } ?? []
    for (source, name) in graphFiles + evaluationFiles + [(request.traceOutput, "counterexample.json")] {
      guard FileManager.default.fileExists(atPath: source.path) else { continue }
      let destination = directory.appendingPathComponent(name)
      if name == graphName || name == "tlc-evaluation.bin" {
        let root = request.workingDirectory.resolvingSymlinksInPath().standardizedFileURL
        let resolved = try RetainedFiles.resolve(source, beneath: root)
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        let protected = (request.protectedToolInputs + [request.traceOutput, destination])
          .map { $0.resolvingSymlinksInPath().standardizedFileURL }
        let inputs = request.inputDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              resolved != root, !protected.contains(resolved),
              resolved != inputs, !resolved.path.hasPrefix(inputs.path + "/") else {
          throw EvidenceFormatError.invalidField(record: source.path, field: "tool output must be a distinct regular working file")
        }
      }
      if FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.removeItem(at: destination)
      }
      if name == graphName || name == "tlc-evaluation.bin" {
        // The retained file owns the complete stream; later runs can reuse the working path.
        try FileManager.default.moveItem(at: source, to: destination)
      } else {
        try FileManager.default.copyItem(at: source, to: destination)
      }
    }
  }
}

private func invocationJSON(
  request: TLCProcessRequest,
  process: TLCProcessResult?,
  failure: TLCProcessExecutionFailure?
) -> [String: Any] {
  var record: [String: Any] = [
    "arguments": request.launchArguments.map { redactingSecrets(in: $0) }
  ]
  if let process { record["exitStatus"] = process.status }
  if let failure { record["executionError"] = redactingSecrets(in: failure.message) }
  return record
}

package func bundleInputJSON(_ bundle: TLAModuleBundle) -> [[String: String]] {
  var inputs = bundle.files.map {
    ["file": "\($0.name).tla", "sha256": SHA256.hex(Data($0.tla.utf8))]
  }
  if let cfg = bundle.root.cfg {
    inputs.append([
      "file": "\(bundle.root.name).cfg",
      "sha256": SHA256.hex(Data(cfg.utf8))
    ])
  }
  return inputs
}

func pinJSON(_ pin: TLCReferencePin) -> [String: Any] {
  [
    "tag": pin.tag,
    "commit": pin.commit,
    "jarSHA256": pin.jarSHA256,
    "javaDistribution": pin.javaDistribution,
    "javaVersion": pin.javaVersion,
    "javaArchiveSHA256": pin.javaArchiveSHA256,
    "bridgeClass": pin.bridgeClass,
    "bridgeSourceHashes": pin.bridgeSourceHashes,
    "bridgeBinarySHA256": pin.bridgeBinarySHA256
  ]
}

package enum TLCReferenceInspector {
  package static func inspect(
    artifacts: TLCReferenceArtifacts,
    javaExecutable: URL,
    directory: URL
  )
    throws -> TLCReferenceArtifacts {
    // The pinned TLC manifest can extend the Java classpath with adjacent JARs.
    let jarDirectories = Set([artifacts.jar.deletingLastPathComponent(),
      artifacts.jar.resolvingSymlinksInPath().deletingLastPathComponent()])
    for directory in jarDirectories {
      for name in ["CommunityModules-deps.jar", "CommunityModules.jar"]
        where FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
        throw FiniteGraphCaseError.pinMismatch("implicit TLC classpath entry: \(name)")
      }
    }
    let manifest = try executeProcess(
      executable: URL(fileURLWithPath: "/usr/bin/unzip"),
      arguments: ["-p", artifacts.jar.path, "META-INF/MANIFEST.MF"], directory: directory,
      timeout: 10
    )
    guard manifest.status == 0 else {
      throw FiniteGraphCaseError.pinMismatch("TLC JAR manifest")
    }
    let runtime = try executeProcess(
      executable: javaExecutable, arguments: ["-XshowSettings:properties", "-version"],
      directory: directory, timeout: 10
    )
    guard runtime.status == 0 else { throw FiniteGraphCaseError.pinMismatch("Java runtime") }
    let properties = parseProperties(runtime.stdout + "\n" + runtime.stderr)
    let architecture: String
    switch properties["os.arch"] {
    case "aarch64", "arm64": architecture = "arm64"
    case "amd64", "x86_64": architecture = "x86_64"
    default: throw FiniteGraphCaseError.pinMismatch("Java architecture")
    }
    guard let version = properties["java.runtime.version"], let vendor = properties["java.vendor"]
    else {
      throw FiniteGraphCaseError.pinMismatch("Java runtime properties")
    }
    return TLCReferenceArtifacts(
      jar: artifacts.jar, javaArchive: artifacts.javaArchive, bridgeSources: artifacts.bridgeSources,
      bridgeBinary: artifacts.bridgeBinary,
      jarManifest: manifest.stdout,
      runtime: TLCJavaRuntimeIdentity(
        version: version, vendor: vendor, architecture: architecture, properties: properties)
    )
  }

  private static func parseProperties(_ output: String) -> [String: String] {
    output.split(separator: "\n").reduce(into: [:]) { properties, line in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let separator = trimmed.range(of: " = ") else { return }
      properties[String(trimmed[..<separator.lowerBound])] = String(
        trimmed[separator.upperBound...])
    }
  }
}

func executeProcess(
  executable: URL,
  arguments: [String],
  directory: URL,
  timeout: TimeInterval,
  environment: [String: String]? = nil
) throws -> TLCProcessResult {
  let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(
    at: outputDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? FileManager.default.removeItem(at: outputDirectory) }
  let stdoutURL = outputDirectory.appendingPathComponent("stdout")
  let stderrURL = outputDirectory.appendingPathComponent("stderr")
  try Data().write(to: stdoutURL)
  try Data().write(to: stderrURL)
  let status: Int32?
  #if os(Linux)
  status = try executeLinuxProcess(executable: executable, arguments: arguments, directory: directory,
    timeout: timeout, environment: environment, stdout: stdoutURL, stderr: stderrURL)
  #else
  let process = Process()
  process.executableURL = executable
  process.currentDirectoryURL = directory
  process.arguments = arguments
  process.environment = environment
  let stdout = try FileHandle(forWritingTo: stdoutURL)
  defer { try? stdout.close() }
  let stderr = try FileHandle(forWritingTo: stderrURL)
  defer { try? stderr.close() }
  // Files need no pipe-draining workers and cannot block waiting for an
  // inherited descriptor to close after the launched process exits.
  process.standardOutput = stdout
  process.standardError = stderr
  let termination = DispatchSemaphore(value: 0)
  process.terminationHandler = { _ in termination.signal() }
  do {
    try process.run()
  } catch {
    throw TLCProcessError.failedToStart(error.localizedDescription)
  }
  if termination.wait(timeout: .now() + timeout) == .timedOut {
    process.terminate()
    if termination.wait(timeout: .now() + 0.5) == .timedOut {
      _ = kill(process.processIdentifier, SIGKILL)
      _ = termination.wait(timeout: .now() + 0.5)
    }
    status = nil
  } else {
    status = process.terminationStatus
  }
  #endif
  let stdoutText = try String(contentsOf: stdoutURL, encoding: .utf8)
  let stderrText = try String(contentsOf: stderrURL, encoding: .utf8)
  guard let status else {
    throw TLCProcessError.timedOut(partialStdout: stdoutText, partialStderr: stderrText)
  }
  return TLCProcessResult(status: status, stdout: stdoutText, stderr: stderrText)
}

#if os(Linux)
private func executeLinuxProcess(
  executable: URL, arguments: [String], directory: URL, timeout: TimeInterval,
  environment: [String: String]?, stdout: URL, stderr: URL
) throws -> Int32? {
  func checked(_ result: Int32) throws {
    guard result == 0 else {
      throw TLCProcessError.failedToStart(String(cString: strerror(result)))
    }
  }

  // Foundation's Linux termination socket can stay open in descendants.
  // Wait on the direct child and keep only stdin and the capture files open.
  typealias ChangeDirectory = @convention(c) (UnsafeMutablePointer<posix_spawn_file_actions_t>,
    UnsafePointer<CChar>) -> Int32
  typealias CloseDescriptors = @convention(c) (UnsafeMutablePointer<posix_spawn_file_actions_t>, Int32) -> Int32
  guard let changeDirectory = dlsym(nil, "posix_spawn_file_actions_addchdir_np"),
        let closeDescriptors = dlsym(nil, "posix_spawn_file_actions_addclosefrom_np") else {
    throw TLCProcessError.failedToStart("Linux process capture requires glibc 2.34 or later")
  }
  var actions = posix_spawn_file_actions_t()
  try checked(posix_spawn_file_actions_init(&actions))
  defer { posix_spawn_file_actions_destroy(&actions) }
  let addDirectory = unsafeBitCast(changeDirectory, to: ChangeDirectory.self)
  let closeFrom = unsafeBitCast(closeDescriptors, to: CloseDescriptors.self)
  try checked(directory.path.withCString { addDirectory(&actions, $0) })
  try checked(posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdout.path, O_WRONLY, 0))
  try checked(posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderr.path, O_WRONLY, 0))
  try checked(closeFrom(&actions, STDERR_FILENO + 1))

  var attributes = posix_spawnattr_t()
  try checked(posix_spawnattr_init(&attributes))
  defer { posix_spawnattr_destroy(&attributes) }
  try checked(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP)))

  var argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
  var envp = (environment ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") } + [nil]
  defer {
    argv.forEach { free($0) }
    envp.forEach { free($0) }
  }
  guard argv.dropLast().allSatisfy({ $0 != nil }), envp.dropLast().allSatisfy({ $0 != nil }) else {
    throw TLCProcessError.failedToStart("Unable to allocate process arguments or environment")
  }
  var pid: pid_t = 0
  try checked(posix_spawn(&pid, executable.path, &actions, &attributes, &argv, &envp))
  let launchedPID = pid

  func wait(until deadline: DispatchTime) throws -> Int32? {
    var status: Int32 = 0
    repeat {
      let result = waitpid(launchedPID, &status, WNOHANG)
      if result == launchedPID {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : signal
      }
      if result < 0 && errno != EINTR {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
      if DispatchTime.now() >= deadline { return nil }
      Thread.sleep(forTimeInterval: 0.005)
    } while true
  }

  if let status = try wait(until: DispatchTime.now() + timeout) { return status }
  _ = kill(launchedPID, SIGTERM)
  if try wait(until: DispatchTime.now() + 0.5) == nil {
    _ = kill(launchedPID, SIGKILL)
    if try wait(until: DispatchTime.now() + 0.5) == nil {
      DispatchQueue.global().async {
        var status: Int32 = 0
        while waitpid(launchedPID, &status, 0) < 0 && errno == EINTR {}
      }
    }
  }
  return nil
}
#endif

extension TLCProcessRequest {
  package func selecting(
    bundle: TLAModuleBundle,
    work: URL, runID: UUID, invocation: TLCInvocationKind
  ) throws -> TLCProcessRequest {
    let configuration = finiteGraphCase
    let selected = try FiniteGraphCase(id: configuration.id, exploration: configuration.exploration,
      moduleSHA256: SHA256.hex(Data(bundle.tla.utf8)), cfgSHA256: SHA256.hex(Data(bundle.cfg.utf8)),
      arguments: configuration.arguments, environment: configuration.environment, pin: configuration.pin,
      renderedActions: configuration.renderedActions, symmetryGenerators: configuration.symmetryGroup)
    return TLCProcessRequest(javaExecutable: javaExecutable, jar: jar,
      bridgeJar: bridgeJar, supplementalJar: supplementalJar, bundle: bundle,
      graphEvents: work.appendingPathComponent("events.jsonl"), traceOutput: work.appendingPathComponent("counterexample.json"),
      workingDirectory: work, finiteGraphCase: selected, runID: runID, timeout: timeout,
      invocation: invocation, referenceArtifacts: referenceArtifacts)
  }

}

extension TLAModuleBundle {
  /// TLC evaluates `A \cdot B` only with `-Dtlc2.tool.impl.Tool.cdot=true`. tlaplus/Examples' own CI sets the property
  /// for every module that uses `\cdot` (`.github/scripts/tla_utils.py`), and the specs that use it assume it is set.
  /// `\cdot` inside a comment, `(* ... *)` (which nests) or after `\*`, does not count.
  var usesActionComposition: Bool {
    files.contains { file in
      var depth = 0
      var code = ""
      var rest = Substring(file.tla)
      while let first = rest.first {
        if rest.hasPrefix("(*") { depth += 1; rest = rest.dropFirst(2); continue }
        if depth > 0, rest.hasPrefix("*)") { depth -= 1; rest = rest.dropFirst(2); continue }
        if depth == 0, rest.hasPrefix("\\*") { rest = rest.drop { $0 != "\n" }; continue }
        if depth == 0 { code.append(first) }
        rest = rest.dropFirst()
      }
      return code.contains("\\cdot")
    }
  }

}
