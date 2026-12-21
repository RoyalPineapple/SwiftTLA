import CompilerComparison
import Foundation
import SwiftTLA
import Testing
import UpstreamParity

/// Whether the pinned TLC is installed for this run: FINITE_GRAPH_TOOL_ROOT names its folder.
var pinnedTLCIsInstalled: Bool { ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil }

/// Runs the pinned TLC on an exported specification and returns the number of distinct states it reports,
/// with its output.
///
/// `checks` names the checks TLC makes; nil selects every check. A reachability goal is exported as "this never
/// happens", so TLC stops when it reaches one: leave goals out when the whole graph must be counted.
func pinnedTLCDistinctStates(
    _ rendered: any GraphSpecification, id: String, checking checks: Set<String>? = nil
) throws -> (distinct: Int, output: String) {
    let bundle = try rendered.tlaBundle(checking: checks ?? rendered.checkNames, checkDeadlock: false)
    return try pinnedTLCDistinctStates(bundle, id: id)
}

func pinnedTLCDistinctStates(_ bundle: TLAModuleBundle, id: String) throws -> (distinct: Int, output: String) {
    let (outcome, stdout) = try pinnedTLCRun(bundle: bundle, id: id)
    try #require(outcome == .completed, "\(stdout)")

    // TLC prints progress counts during exploration and a final summary after completion.
    let marker = try #require(stdout.range(of: " distinct states found", options: .backwards), "\(stdout)")
    let digits = stdout[..<marker.lowerBound].reversed().prefix { $0.isNumber }.reversed()
    return (try #require(Int(String(digits)), "\(stdout)"), stdout)
}

/// Runs the pinned TLC on independently supplied module text and its declared import edges.
func pinnedTLCRun(
    modules: [(name: String, tla: String)], root: String, cfg: String, id: String,
    dependencies: [TLAModuleBundle.ModuleDependency] = []
) throws -> (outcome: TLCExecutionOutcome, output: String) {
    let roots = modules.filter { $0.name == root }
    try #require(roots.count == 1, "Expected one source for \(root)")
    let imports = modules.filter { $0.name != root }.map { TLAModuleFile(name: $0.name, tla: $0.tla) }
    let bundle = TLAModuleBundle.external(root: .init(name: root, tla: roots[0].tla, cfg: cfg),
                                          imports: imports, dependencies: dependencies)
    return try pinnedTLCRun(bundle: bundle, id: id)
}

func pinnedTLCRun(
    bundle: TLAModuleBundle, id: String,
    inspect: (TLCExecutionOutcome, URL) throws -> Void = { _, _ in }
) throws -> (outcome: TLCExecutionOutcome, output: String) {
    let (tools, pin) = try pinnedTLCToolchain()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let retained = directory.appendingPathComponent("observed")
    let outcome = try GeneratedTLCOracle.run(
        bundle: bundle, id: id, maximumStates: 100_000, timeout: 120,
        tools: tools, pin: pin, workRoot: directory, retained: retained,
        invocation: .propertyCheck, renderedActions: [], process: TLCProcessAdapter())
    let stdout = try String(contentsOf: retained.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
    try inspect(outcome, retained)
    return (outcome, stdout)
}

func pinnedTLCToolchain() throws -> (ResolvedTLCToolchain, TLCReferencePin) {
    let project = packageRoot()
    let toolRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
    let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
        project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "x86_64"
    #endif
    let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: toolRoot)
    let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: project, pin: pin)
    return (tools, pin)
}
