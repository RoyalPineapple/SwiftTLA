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
    _ rendered: RenderedSpecification, id: String, checking checks: Set<String>? = nil
) throws -> (distinct: Int, output: String) {
    let project = packageRoot()
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
    let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
        project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "x86_64"
    #endif
    let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: root)
    let tools = try ResolvedTLCToolchain(toolRoot: root, projectRoot: project, pin: pin)

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let bundle = try rendered.tlaBundle(checking: checks ?? rendered.checkNames, checkDeadlock: false)
    for file in bundle.files {
        try Data(file.tla.utf8).write(to: directory.appendingPathComponent(file.name + ".tla"))
    }
    try Data(bundle.cfg.utf8).write(to: directory.appendingPathComponent("model.cfg"))

    let inputs = try TLCProcessRequest.declaredBundle(
        root: directory.appendingPathComponent(bundle.root.name + ".tla"),
        configuration: directory.appendingPathComponent("model.cfg"), imports: [], dependencies: [])
    let retained = directory.appendingPathComponent("observed")
    let outcome = try GeneratedTLCOracle.run(
        bundle: inputs, id: id, maximumStates: 100_000, timeout: 120,
        tools: tools, pin: pin, workRoot: directory, retained: retained,
        invocation: .propertyCheck, renderedActions: [], process: TLCProcessAdapter())
    let stdout = try String(contentsOf: retained.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
    try #require(outcome == .completed, "\(stdout)")

    // TLC reports "<generated> states generated, <distinct> distinct states found".
    let marker = try #require(stdout.range(of: " distinct states found"), "\(stdout)")
    let digits = stdout[..<marker.lowerBound].reversed().prefix { $0.isNumber }.reversed()
    return (try #require(Int(String(digits)), "\(stdout)"), stdout)
}
