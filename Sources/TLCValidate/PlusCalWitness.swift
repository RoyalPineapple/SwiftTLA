import Foundation
import SwiftTLA
import UpstreamParity

/// The official PlusCal translator as an independent witness of what the compiler means.
///
/// The exported PlusCal file holds the algorithm in its comment and our translation between
/// `\* BEGIN TRANSLATION` and `\* END TRANSLATION`. A copy goes to `pcal.trans` from the pinned
/// `tla2tools.jar`, which replaces that section with its own translation. TLC explores both modules
/// with the same configuration and no checks, and the two complete state graphs must be equal. The
/// graphs are compared, not the text: the translator chooses its own layout and helper names.
private enum PlusCalWitnessError: Error, CustomStringConvertible {
    case usage
    case unknownCase(String)
    case invalidToolchain
    case outputExists(String)
    case translatorRejected(String)
    case incomplete(String)

    var description: String {
        switch self {
        case .usage:
            "Usage: tlc-validate oracle pluscal-witness --case <id> --output <new-directory> --maximum-states <positive-integer>"
        case .unknownCase(let id): "unknown case: \(id)"
        case .invalidToolchain: "invalid pinned TLC toolchain"
        case .outputExists(let path): "output already exists: \(path)"
        case .translatorRejected(let log): "the PlusCal translator rejected the exported algorithm; see \(log)"
        case .incomplete(let side): "TLC did not complete the \(side) graph"
        }
    }
}

func runPlusCalWitness(_ arguments: [String]) throws -> Bool {
    guard arguments.count == 6, arguments[0] == "--case", arguments[2] == "--output",
          arguments[4] == "--maximum-states", let maximumStates = Int(arguments[5]), maximumStates > 0 else {
        throw PlusCalWitnessError.usage
    }
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let manifest = try decode(FiniteGraphManifest.self, at: root.appendingPathComponent("Verification/FiniteGraph/cases.json"))
    guard let declaration = manifest.cases.first(where: { $0.id == arguments[1] }) else {
        throw PlusCalWitnessError.unknownCase(arguments[1])
    }
    let output = URL(fileURLWithPath: arguments[3]).standardizedFileURL
    guard !FileManager.default.fileExists(atPath: output.path) else { throw PlusCalWitnessError.outputExists(output.path) }

    let toolRoot = URL(fileURLWithPath: try requiredEnvironment("FINITE_GRAPH_TOOL_ROOT", ProcessInfo.processInfo.environment))
    let lock = try decode(PinnedTLCToolchain.self, at: root.appendingPathComponent("Verification/FiniteGraph/toolchain.json"))
    guard lock.schema == "TLCReferencePin", let archive = lock.java.archives[try normalizedArchitecture()] else {
        throw PlusCalWitnessError.invalidToolchain
    }
    let pin = try referencePin(from: lock, javaArchive: archive, toolRoot: toolRoot)
    let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: root, pin: pin)
    let timeout = TimeInterval(ProcessInfo.processInfo.environment["SWIFTTLA_ORACLE_TIMEOUT_SECONDS"] ?? "1800") ?? 0
    guard timeout.isFinite, timeout > 0 else { throw PlusCalWitnessError.usage }

    let rendered = try declaration.renderModel(root: root)
    // Both translations name the selected behavior Spec. A direct TLA profile name
    // would disappear when the official translator replaces the translation section.
    let ours = try rendered.plusCalBundle(checking: [], checkDeadlock: false)

    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let translation = output.appendingPathComponent("translator")
    try FileManager.default.createDirectory(at: translation, withIntermediateDirectories: false)
    let source = translation.appendingPathComponent("\(ours.root.name).tla")
    try Data(ours.root.tla.utf8).write(to: source, options: .atomic)
    let log = translation.appendingPathComponent("pcal.trans.log")
    guard try translate(source, java: tools.java, jar: tools.jar, log: log) else {
        throw PlusCalWitnessError.translatorRejected(log.path)
    }
    let translated = try String(contentsOf: source, encoding: .utf8)
    let theirs = try GeneratedTLCOracle.translatorBundle(translated, replacingTranslationIn: ours)

    let work = output.appendingPathComponent("work")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
    var graphs: [URL] = []
    for (side, bundle) in [("ours", ours), ("translator-graph", theirs)] {
        let retained = output.appendingPathComponent(side == "ours" ? "ours-graph" : side)
        let outcome = try GeneratedTLCOracle.run(bundle: bundle, id: declaration.id, maximumStates: maximumStates,
            timeout: timeout, tools: tools, pin: pin, workRoot: work, retained: retained,
            invocation: .finiteGraph, renderedActions: rendered.actions, process: TLCProcessAdapter())
        guard outcome == .completed else { throw PlusCalWitnessError.incomplete(side) }
        graphs.append(retained.appendingPathComponent("graph-events.bin.gz"))
    }
    let comparison = output.appendingPathComponent("comparison")
    try FileManager.default.createDirectory(at: comparison, withIntermediateDirectories: false)
    // pcal.trans inlines a single loop without a pc into Next. Only rename that side,
    // and only if our entire Next is the same single, parameterless action.
    let inlined = rendered.actions.count == 1 && rendered.actions[0].arguments.isEmpty
        && ours.root.tla.contains("\nNext == \(rendered.actions[0].emittedBaseName)\n")
        && !translated.contains("\n\(rendered.actions[0].emittedBaseName) ==")
    let difference = try ValidationEvidenceComparison.compareTLCGraphs(caseID: declaration.id,
        generated: graphs[0], reference: graphs[1], actions: rendered.actions, in: comparison,
        spoolExecutable: validationExecutableURL(), referenceKind: inlined ? "pluscal-next" : "upstream")
    let report: [String: Any] = [
        "schema": "swifttla.pluscal-translator-witness", "caseID": declaration.id,
        "result": difference == nil ? "exact" : "different", "difference": (difference as Any?) ?? NSNull()
    ]
    try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        .write(to: output.appendingPathComponent("comparison.json"), options: .atomic)
    print("pluscal witness \(declaration.id): \(difference == nil ? "exact" : "different: \(difference!)")")
    return difference == nil
}

/// Runs `pcal.trans` on the file in place. `-nocfg` keeps the configuration the export selected.
private func translate(_ source: URL, java: URL, jar: URL, log: URL) throws -> Bool {
    guard FileManager.default.createFile(atPath: log.path, contents: nil) else { return false }
    let handle = try FileHandle(forWritingTo: log)
    defer { try? handle.close() }
    let process = Process()
    process.executableURL = java
    process.arguments = ["-cp", jar.path, "pcal.trans", "-nocfg", source.lastPathComponent]
    process.currentDirectoryURL = source.deletingLastPathComponent()
    process.standardOutput = handle
    process.standardError = handle
    try process.run()
    process.waitUntilExit()
    let translated = try String(contentsOf: source, encoding: .utf8)
    return process.terminationReason == .exit && process.terminationStatus == 0
        && translated.contains("\\* BEGIN TRANSLATION") && translated.contains("\\* END TRANSLATION")
}
