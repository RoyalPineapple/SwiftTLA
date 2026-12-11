import Foundation
import PortTestScope
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ScenarioValidationTests {
    @Test("registered scenarios retain exhausted graphs or decisive counterexamples with declared outcomes",
        arguments: try withPublishedPorts { try scenarioShard(of: modelValidationScenarios().map(\.id)) })
    func validatesRegisteredScenarios(id: String) throws {
        let scenario = try #require(modelValidationScenarios().first { $0.id == id }).scenario
        let run = try NativeScenarioRun(scenario, maximumStates: 10_000_000)
        try run.validateExpectations()
        if let graph = run.native.graph { #expect(graph.isComparable) }
        #expect(Set(run.native.checks.properties.keys) == run.native.rendered.checkNames)
    }
}

private struct ScenarioShardError: Error, CustomStringConvertible {
    let value: String
    var description: String { "SWIFTTLA_SCENARIO_SHARD must be <index>/<count> with 0 <= index < count, not \(value)" }
}

/// CI runs the scenarios in parallel shards: `SWIFTTLA_SCENARIO_SHARD=k/n` selects every scenario whose
/// position in the registration order is k modulo n, so the n shards together run every scenario once.
/// Unset, the test runs every scenario. A malformed value fails the test instead of selecting nothing.
private func scenarioShard(of ids: [String]) throws -> [String] {
    guard let value = ProcessInfo.processInfo.environment["SWIFTTLA_SCENARIO_SHARD"] else { return ids }
    let parts = value.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let index = Int(parts[0]), let count = Int(parts[1]),
          count > 0, (0..<count).contains(index), count <= ids.count else {
        throw ScenarioShardError(value: value)
    }
    return ids.enumerated().filter { $0.offset % count == index }.map(\.element)
}
