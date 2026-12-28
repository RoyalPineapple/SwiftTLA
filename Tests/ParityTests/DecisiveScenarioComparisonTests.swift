import Foundation
import Testing
import SwiftTLA
import UpstreamParity

struct DecisiveScenarioComparisonTests {
    @Test("targeted reachability shares BFS transitions and retains witnesses before the state limit")
    func boundsReachabilitySearch() throws {
        let initial = try TraceReplayQueries.Machine.initialMachines()
        let first = try #require(try ReachabilityGraph<TraceReplayQueries.Machine>.reachabilityWitness(
            initialMachines: initial, property: .Started, maximumStates: 1))
        #expect(first.map { $0.state.state.x } == [0])
        let later = try #require(try ReachabilityGraph<TraceReplayQueries.Machine>.reachabilityWitness(
            initialMachines: initial, property: .Later, maximumStates: 4))
        #expect(later.map { $0.state.state.x } == [0, 1, 2, 3, 4])
        #expect(throws: ExplorationError.stateLimitExceeded(3)) {
            try ReachabilityGraph<TraceReplayQueries.Machine>.reachabilityWitness(
                initialMachines: initial, property: .Later, maximumStates: 3)
        }
        #expect(throws: ExplorationError.self) {
            try ReachabilityGraph<TraceReplayQueries.Machine>.reachabilityWitness(
                initialMachines: initial, property: .BelowThree, maximumStates: 4)
        }
    }

    @Test("decisive checks keep earlier goal occurrences and cannot certify a later goal")
    func preservesGoalsAtTheStop() throws {
        let scenario = try #require(TraceReplayQueries.scenarios().first)
        let rendered = try checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift")
        let run = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: 5)
        guard case .counterexample(let native) = run.native else {
            Issue.record("Expected to stop when x reaches three")
            return
        }
        func trace(through last: Int) throws -> Data {
            let states: [[Any]] = (0...last).map { [$0 + 1, ["x": $0]] }
            let moves: [[Any]] = (0..<last).map { [states[$0], ["name": "Next"], states[$0 + 1]] }
            return try JSONSerialization.data(withJSONObject: [
                "vars": ["x"], "counterexample": ["state": states, "action": moves]
            ] as [String: Any])
        }
        let comparison = try native.compare(data: trace(through: 2), outcome: .safetyViolation,
            stdout: "Error: Invariant \(rendered.violationOperator(for: "ReachedTwo")) is violated.\n")
        try run.validateReachability(comparison)
        guard case .reached(let witness) = comparison.swiftResult else {
            Issue.record("Missing native goal witness")
            return
        }
        #expect(witness.steps.map(\.action) == [nil, "Next", "Next"])
        #expect(throws: EvidenceFormatError.invalidField(record: "Later", field: "unconfirmed reachability witness")) {
            try native.compare(data: trace(through: 4), outcome: .safetyViolation,
                stdout: "Error: Invariant \(rendered.violationOperator(for: "Later")) is violated.\n")
        }
    }

    @Test("initial invariant failures use the pinned TLC diagnostic and retain the full one-state witness")
    func comparesInitialFailure() throws {
        let scenario = try #require(TraceReplayInitialFailure.scenarios().first)
        let run = try NativeScenarioRun(scenario, rendered: checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift"), maximumStates: 1)
        guard case .counterexample(let native) = run.native else {
            Issue.record("Expected an initial counterexample")
            return
        }
        let data = Data(#"{"vars":["x"],"counterexample":{"state":[[1,{"x":3}]],"action":[]}}"#.utf8)
        let comparison = try native.compare(data: data, outcome: .safetyViolation,
            stdout: "Error: Invariant BelowThree is violated by the initial state:\n")
        try run.validateCounterexample(comparison)
        #expect(run.native.graph == nil)
    }

    @Test("a decisive deadlock comparison checks the final state's generated successors")
    func comparesDeadlock() throws {
        let scenario = try #require(TraceReplayDeadlock.scenarios().first)
        let run = try NativeScenarioRun(scenario, rendered: checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift"), maximumStates: 1)
        guard case .counterexample(let native) = run.native else {
            Issue.record("Expected a deadlock counterexample")
            return
        }
        let data = Data(#"{"vars":["x"],"counterexample":{"state":[[1,{"x":0}]],"action":[]}}"#.utf8)
        let comparison = try native.compare(data: data, outcome: .deadlock, stdout: "Error: Deadlock reached.\n")
        try run.validateCounterexample(comparison)
        #expect(comparison.check == .deadlock)
        #expect(run.native.graph == nil)
    }

    @Test("an infinite scenario compares a complete counterexample without requiring a graph")
    func comparesDecisiveTrace() throws {
        let scenario = try #require(TraceReplayCounter.scenarios().first)
        let run = try NativeScenarioRun(scenario, rendered: checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift"), maximumStates: 3)
        guard case .counterexample(let native) = run.native else {
            Issue.record("Expected decisive checking")
            return
        }
        #expect(run.native.graph == nil)
        #expect(native.checks.deadlock == .unavailable)
        let comparison = try native.compare(data: decisiveTraceData(), outcome: .safetyViolation,
            stdout: "Error: Invariant BelowThree is violated.\n")
        try run.validateCounterexample(comparison)
        guard case .violated(let trace) = comparison.tlcResult else {
            Issue.record("Missing full TLC witness")
            return
        }
        #expect(trace.steps.count == 4)
        #expect(trace.steps.last?.state == CanonicalState(bindings: ["x": .integer(3)]).key)
        for outcome in [TLCExecutionOutcome.completed, .failed(exitStatus: 255), .deadlock, .livenessViolation] {
            #expect(throws: EvidenceFormatError.self) {
                try native.compare(data: decisiveTraceData(), outcome: outcome,
                    stdout: "Error: Invariant BelowThree is violated.\n")
            }
        }
        #expect(throws: EvidenceFormatError.self) {
            try native.compare(data: decisiveTraceData(), outcome: .safetyViolation,
                stdout: "Error: Invariant Different is violated.\n")
        }
    }

    @Test("trace replay rejects noninitial states, invalid transitions, labels, and incomplete witnesses")
    func rejectsInvalidTraces() throws {
        let initial = try TraceReplayCounter.Machine.initialMachines()
        let actions = try checkedFixture(TraceReplayCounter.Machine.self, in: "DecisiveScenarioFixtures.swift").actions
        let original = String(decoding: try decisiveTraceData(), as: UTF8.self)
        for text in [original.replacingOccurrences(of: "\"x\":0", with: "\"x\":1"),
                     original.replacingOccurrences(of: "\"x\":2", with: "\"x\":9"),
                     original.replacingOccurrences(of: "\"Next\"", with: "\"Unknown\""),
                     String(original.dropLast(2))] {
            #expect(throws: TLCTraceError.self) {
                try TLCTraceParser().replayCounterexample(Data(text.utf8), initialMachines: initial,
                    renderedActions: actions, maximumStates: 100, checkingDeadlock: false)
            }
        }
    }
}

func decisiveTraceData() throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/FiniteGraph/TLCTrace/violation-counterexample.json"))
}
