import Foundation
import SwiftTLA
import Testing
import UpstreamParity

/// Capture this input on both backends and compare complete snapshots, labeled edges and selected results.
/// Retain the capture until the caller cleans its directory, so a control can compare against the same TLC run.
@discardableResult
func expectCompleteConfiguredTLCMatch<Scenario: ModelValidationScenario>(scenario: Scenario, caseID: String,
    rendered: any GraphSpecification, maximumStates: Int, in directory: URL, violations: Set<String> = []
) throws -> (nativeReport: NativeValidationReport, oracle: URL) {
    let project = packageRoot()
    let toolRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
    let toolchain = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
        project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "x86_64"
    #endif
    let pin = try referencePin(from: toolchain, javaArchive: #require(toolchain.java.archives[architecture]), toolRoot: toolRoot)
    let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: project, pin: pin)

    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let native = directory.appendingPathComponent("swift")
    let oracle = directory.appendingPathComponent("tlc")
    let swiftReport = try NativeValidationRunner.run(scenario: scenario, caseID: caseID, rendered: rendered,
        maximumStates: maximumStates, to: native)
    let tlcReport = try GeneratedTLCOracle.capture(scenario: scenario, id: caseID, rendered: rendered,
        maximumStates: maximumStates, timeout: 120, tools: tools, pin: pin, to: oracle)
    let comparison = try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: caseID,
        native: native, oracle: oracle, rendered: rendered, to: directory.appendingPathComponent("comparison"))
    try #require(swiftReport.graphComplete && tlcReport.graphComplete && comparison.graphCompared)
    let differingProperties = Set(swiftReport.properties.keys).union(tlcReport.properties.keys).sorted().compactMap { name -> String? in
        let swift = swiftReport.properties[name]
        let tlc = tlcReport.properties[name]
        guard swift != tlc else { return nil }
        return "\(name): Swift=\(swift?.rawValue ?? "missing"), TLC=\(tlc?.rawValue ?? "missing")"
    }
    let detail = ([comparison.difference ?? "no difference recorded"] + differingProperties).joined(separator: "; ")
    try #require(comparison.result == .exact, "\(caseID): \(detail)")
    #expect(Set(comparison.properties.keys) == rendered.checkNames)
    #expect(comparison.properties.count == scenario.checking.properties.count)
    #expect(violations.isSubset(of: rendered.checkNames))
    for (name, verdict) in comparison.properties {
        let expected: ValidationVerdict = violations.contains(name) ? .violated
            : (rendered.reachabilityNames.contains(name) ? .reached : .satisfied)
        #expect(verdict == expected, "\(caseID): \(name)")
    }
    return (swiftReport, oracle)
}
