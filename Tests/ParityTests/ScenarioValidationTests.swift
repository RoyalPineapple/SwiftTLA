import Foundation
import PortTestScope
import Testing
@_spi(Checking) import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ScenarioValidationTests {
    @Test("registered scenarios meet their declared search and outcome requirements",
        arguments: try withPublishedPorts { try scenarioShard(of: modelValidationScenarios().map(\.id)) })
    // Each case parses the original port. SwiftParser can exhaust the smaller macOS test worker stack.
    @MainActor
    func validatesRegisteredScenarios(id: String) throws {
        let scenario = try #require(modelValidationScenarios().first { $0.id == id }).scenario
        if case .simulation = scenario.checkingMode {
            try checkSimulation(scenario, id: id)
            return
        }
        if let properties = prefixChecks[id], ProcessInfo.processInfo.environment["SWIFTTLA_FULL_DIAGNOSTICS"] != "1" {
            try checkPrefix(scenario, id: id, properties: properties)
            return
        }
        if let bound = boundedSafetySearches[id] {
            try checkBoundedSafety(scenario, id: id, bound: bound)
            return
        }
        if let budget = safetySearches[id] {
            try exhaustSafety(scenario, id: id, budget: budget)
            return
        }
        let run = try NativeScenarioRun(scenario, maximumStates: 10_000_000)
        try run.validateExpectations()
        if let graph = run.native.graph { #expect(graph.isComparable) }
        #expect(Set(run.native.checks.properties.keys) == run.native.rendered.checkNames)
    }
}

private func checkSimulation<Scenario: ModelValidationScenario>(_ scenario: Scenario, id: String) throws {
    let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: output) }
    let report = try NativeValidationRunner.run(scenario: scenario, caseID: id,
        maximumStates: 10_000_000, to: output)
    try #require(!report.graphComplete)
    try #require(report.publicActions?.allSatisfy { $0.verdict == .passed } ?? true)
    try #require(!report.deadlockSelected && report.deadlock == nil)
    try #require(!scenario.expectations.isEmpty)
    let names = scenario.formalPropertyNames
    try #require(report.properties.count == scenario.expectations.count)
    for (property, expected) in scenario.expectations {
        let name = try #require(names[property])
        try #require(expected == .violated && report.properties[name] == .violated)
    }
    try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: id, report: report, in: output)
    print("Sampled \(id) · \(report.initialStates) traces · \(report.states) states · violation replayed")
}

// These published safety cases need more states or less graph storage. Exhaust the selected
// checks without retaining a second in-memory copy of every labeled edge.
private struct SafetyBudget {
    let maximumStates: Int
    let starts: Int
    let properties: Set<String>
    let expected: (states: Int, edges: Int)?
    var view: String? = nil
}

private let safetySearches: [String: SafetyBudget] = [
    // The full graph with its labeled edges does not fit a 16 GB CI runner.
    "checkpoint-coordination": .init(maximumStates: 6_000_000, starts: 1,
        properties: ["TypeInvariant", "SafetyInvariant"], expected: nil),
    "nano-small": .init(maximumStates: 10_000, starts: 1,
        properties: ["TypeInvariant", "SafetyInvariant"], expected: (3_003, 6_082), view: "ledgerAndMessages"),
    "nano-medium": .init(maximumStates: 1_000_000, starts: 1,
        properties: ["TypeInvariant", "SafetyInvariant"], expected: (529_243, 1_117_390), view: "ledgerAndMessages"),
    "dijkstra-mutex-0": .init(maximumStates: 40_000_000, starts: 4,
        properties: ["MutualExclusion"], expected: (33_288_512, 146_157_712)),
    "elevator-safety-medium": .init(maximumStates: 25_000_000, starts: 19_683,
        properties: ["TypeInvariant", "SafetyInvariant"], expected: nil),
    "multipaxos-smr-multipaxos-mc-small": .init(maximumStates: 2_100_000, starts: 1,
        properties: ["TypeOK", "Linearizability"], expected: (2_062_561, 4_414_926)),
    "boulanger": .init(maximumStates: 10_000_000, starts: 1,
        properties: ["Inv", "MutualExclusion", "TypeOK"], expected: (7_866_982, 52_701_220)),
    "keyvaluestore-mckvssafetysmall": .init(maximumStates: 4_000_000, starts: 1,
        properties: ["TxLifecycle", "TypeInvariant"], expected: (3_409_605, 54_713_799)),
    "slush-small": .init(maximumStates: 300_000, starts: 1,
        properties: ["TypeInvariant"], expected: (274_678, 1_238_926)),
    "slush-medium": .init(maximumStates: 10_000_000, starts: 1,
        properties: ["TypeInvariant"], expected: (9_886_336, 48_820_194))
]

private func exhaustSafety<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, id: String, budget: SafetyBudget
) throws {
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
        from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
    let entry = try #require(manifest.cases.first { $0.id == id })
    try #require(entry.scenario == scenario.name)
    try #require(entry.comparisonMode == .exhaustive)
    let rendered = try renderCorpusValidation(scenario)
    try #require(scenario.usesView == (budget.view != nil))
    try #require(scenario.selectedViewOperator == budget.view)
    let cfg = try #require(rendered.tlaBundle.root.cfg)
    if id == "boulanger" {
        let constraints = cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTRAINT ") }
        try #require(constraints == ["CONSTRAINT withinTicketBound"])
    }
    let views = cfg.split(separator: "\n").filter { $0.hasPrefix("VIEW ") }.map(String.init)
    let expectedViews = budget.view.map { ["VIEW \($0)"] } ?? []
    try #require(views == expectedViews)
    if budget.view != nil {
        let view = try #require(scenario.selectedViewName)
        try #require(view == "ledgerAndMessages")
        // NanoBlockchain projects the ledger and messages. The name alone cannot identify that projection.
        let definitions = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("\(view) == ") }
        try #require(definitions.map(String.init) == ["\(view) == [ledgers |-> distributedLedger, received |-> received]"])
    }
    if id.hasPrefix("nano-") {
        let definitions = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("HashOf(b) ==") }
        try #require(definitions.count == 1)
    }
    try #require(budget.maximumStates <= entry.exploration.maximumStateLimit)
    try #require(rendered.checkNames == budget.properties)
    try #require(rendered.checksDeadlock)
    try #require(scenario.expectations.values.allSatisfy { $0 == .satisfied })
    try #require(scenario.deadlockExpectation == .satisfied)
    let report = try NativeValidationRunner.check(scenario: scenario, rendered: rendered,
        maximumStates: budget.maximumStates).report
    try #require(report.graphComplete && report.initialStates == budget.starts)
    try #require(report.initialEvaluationFailure == nil || report.initialEvaluationFailure == .satisfied)
    try #require(Set(report.properties.keys) == budget.properties)
    try #require(report.properties.values.allSatisfy { $0 == .satisfied })
    if let expected = budget.expected {
        try #require(report.states == expected.states)
        try #require(report.edges == expected.edges)
    }
    try #require(report.deadlockSelected && report.deadlock == .satisfied)
    try #require(report.publicActions?.allSatisfy { $0.verdict == .passed } ?? true)
    let scope = budget.view.map { "VIEW " + $0 } ?? "full snapshots"
    print("Exhausted \(id) · \(scope) · \(report.initialStates) starts · \(report.states) states · \(report.edges) edges")
}

/// A safety search that stops at a state limit. It checks the selected invariants on every state it reaches
/// and fails at the first violation, but it covers only part of the graph: it proves nothing about deadlock
/// or the states beyond the limit. The report says so.
private struct SafetyBound {
    let starts: Int
    let maximumStates: Int
}

// The whole graph of these does not fit a 16 GB CI runner. nano-large searched without a limit grew by about
// 2 GB every 15 minutes until the runner ran out of memory after 2 h 50 min; no run has exhausted it natively.
private let boundedSafetySearches: [String: SafetyBound] = [
    "nano-large": .init(starts: 1, maximumStates: 2_000_000)
]

// Full diagnostics and the independent comparison keep their original exhaustion requirements.
private let abstractGraph7 = "tlc-test-mc-reachability"
private let largeElevator = "elevator-safety-large"
private let prefixChecks: [String: Set<String>] = [
    abstractGraph7: ["Termination", "Live"],
    largeElevator: ["TypeInvariant", "SafetyInvariant"],
    "diagnostic-test-mc-reachability-graphdh": ["Termination", "Live"],
    "diagnostic-test-graphs-workers-graphdh": [
        "__step_assert_initPost_0", "__step_assert_scsr_0", "__step_assert_trc_0", "Termination", "Live", "Refinement"
    ],
    "keyvaluestore-mckvssafetymedium": ["TypeInvariant", "TxLifecycle"],
    "keyvaluestore-mckvssafetylarge": ["TypeInvariant", "TxLifecycle"],
    "slush-large": ["TypeInvariant"],
    "sailfish-2": ["TypeOK", "Agreement", "Liveness"]
]

private func checkPrefix<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, id: String, properties: Set<String>
) throws {
    let coverage = try ScenarioCheckCoverage(scenario)
    let rendered = try renderCorpusValidation(scenario)
    try #require(Set(coverage.selectedProperties) == properties)
    try #require(rendered.checkNames == properties)
    try #require(coverage.checksDeadlock && rendered.checksDeadlock)
    try #require(!scenario.usesView)
    try #require(scenario.behavior == .specification)
    try #require(scenario.deadlockExpectation == .satisfied)
    for (property, expectation) in scenario.expectations {
        let live = id == abstractGraph7 && scenario.formalPropertyNames[property] == "Live"
        try #require(expectation == (live ? ValidationExpectation.violated : .satisfied))
    }

    if id == largeElevator {
        // Each of three riders chooses a floor and destination. Each of two cars chooses a floor.
        try checkBoundedSafety(scenario, id: id, bound: .init(starts: 390_625, maximumStates: 10_000_000))
        return
    }

    // A counterexample or a thrown evaluation error must fail. Unexpected exhaustion
    // also fails, since that could signal dropped transitions or a smaller input.
    let limit = id == abstractGraph7 ? 100_000 : 10_000
    let report = try scenario.checkReport(maximumStates: limit)
    try #require(report.maximumStates == limit && report.checking.checkDeadlock)
    try #require(report.publicActions.allSatisfy { $0.verdict == .passed })
    try #require(report.checking.properties == scenario.checking.properties)
    try #require(report.startingSnapshots.count == 1)
    guard case .incomplete = report.outcome else {
        Issue.record("Expected to reach the state limit for \(id). \(report)")
        return
    }
    print("Bounded search \(id)\n\(report)")
    print("Deadlock · UNDETERMINED · state limit")
    if id == abstractGraph7 {
        print("This prefix does not decide Live. The parity shard checks the fair counterexample separately.")
    }
}

// Stream the search without rendering every starting snapshot into the job log.
private func checkBoundedSafety<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, id: String, bound: SafetyBound
) throws {
    try #require(scenario.expectations.values.allSatisfy { $0 == .satisfied })
    let actions = try scenario.checkPublicActions()
    try #require(actions.allSatisfy { $0.verdict == .passed })
    let initial = try scenario.initialMachines()
    try #require(initial.count == bound.starts)
    let fairness = try scenario.fairnessConditions(on: initial[0])
    var starts = 0
    var states = 0
    do {
        let summary = try scenario.runValidation(initialMachines: initial, maximumStates: bound.maximumStates,
            checking: scenario.checking, stopOnViolation: true, stopOnReachability: false, fairness: fairness) { event in
            switch event {
            case .state(_, _, let isInitial, _, _):
                states += 1
                if isInitial { starts += 1 }
            case .invariantFailure, .temporalSafetyProbeFailure, .deadlock, .evaluationFailure:
                Issue.record("\(id) failed at \(event)")
            case .edge, .reachability: break
            }
        }
        Issue.record("Expected \(id) to reach its limit of \(bound.maximumStates) states, got \(summary.completion)")
    } catch ExplorationError.stateLimitExceeded(let reached) where reached == bound.maximumStates {
        try #require(starts == initial.count)
        try #require(states == bound.maximumStates)
        let claims = scenario.checking.properties.compactMap { scenario.formalPropertyNames[$0] }.sorted()
            .joined(separator: ", ")
        print("BOUNDED, NOT EXHAUSTIVE: \(id) · \(starts) starts · first \(states) states searched")
        print("\(claims) · held on every searched state · UNDETERMINED beyond the limit")
        print("Deadlock · UNDETERMINED · state limit")
    }
}

private struct ScenarioShardError: Error, CustomStringConvertible {
    let value: String
    var description: String {
        "SWIFTTLA_SCENARIO_SHARD must be <index>/<count> with 0 <= index < count and more than "
            + "\(soloScenarios.count) shards, not \(value)"
    }
}

/// Each of these takes from 20 minutes to almost three hours on a CI runner, so each runs alone in its own shard.
private let soloScenarios = ["elevator-safety-medium", "nano-large", "ewd998-chan-0", "checkpoint-coordination"]

/// CI runs the scenarios in parallel shards: `SWIFTTLA_SCENARIO_SHARD=k/n`. Shard k below `soloScenarios.count`
/// runs `soloScenarios[k]` alone; the remaining shards take every other scenario whose position in the
/// registration order matches their index modulo their number. The n shards together run every scenario once.
/// Unset, the test runs every scenario. A malformed value fails the test instead of selecting nothing.
private func scenarioShard(of ids: [String]) throws -> [String] {
    let missing = Set(prefixChecks.keys).union(safetySearches.keys).union(boundedSafetySearches.keys)
        .union(soloScenarios).subtracting(ids)
    guard missing.isEmpty else {
        throw EvidenceFormatError.invalidField(record: "scenario registry", field: "missing scenarios: \(missing.sorted())")
    }
    guard let value = ProcessInfo.processInfo.environment["SWIFTTLA_SCENARIO_SHARD"] else { return ids }
    let parts = value.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let index = Int(parts[0]), let count = Int(parts[1]),
          count > soloScenarios.count, (0..<count).contains(index) else {
        throw ScenarioShardError(value: value)
    }
    if index < soloScenarios.count { return [soloScenarios[index]] }
    let shared = ids.filter { !soloScenarios.contains($0) }
    let sharedCount = count - soloScenarios.count
    return shared.enumerated().filter { $0.offset % sharedCount == index - soloScenarios.count }.map(\.element)
}
