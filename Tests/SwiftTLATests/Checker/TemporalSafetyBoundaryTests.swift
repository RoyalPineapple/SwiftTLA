import Foundation
@_spi(Checking) import SwiftTLA
import Testing
import UpstreamParity

struct TemporalSafetyBoundaryTests {
    @Test("State and action invariants retain the excluded edge without adding it to the native graph")
    func reportsConcreteExcludedArrival() throws {
        typealias Machine = TemporalSafetyAtBoundary.Machine
        let first = try Machine.makeMachine()
        let properties: Set<Machine.Property> = [.BoundedState, .BoundedStep]
        let report = try first.checkReport(properties: properties, checkDeadlock: false, maximumStates: 5)
        try #require(report.selectionSummary == .failed)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the retained graph to exhaust")
            return
        }
        #expect(Set(graph.transitions.keys.map(\.state.x)) == [0, 1, 2])
        for property in properties {
            let analysis = try #require(graph.temporalResults[property])
            try #require(analysis.status == .violated)
            #expect(analysis.reason == .violatingSafetyPrefix)
            #expect(analysis.witness == nil)
            let prefix = try #require(analysis.safetyPrefix)
            try #require(prefix.isOutsideRetainedGraph)
            try #require(prefix.states.map(\.state.x) == [0, 1, 2, 3])
            var replay = first
            for (action, state) in zip(prefix.actions, prefix.states.dropFirst()) {
                try replay.send(#require(action))
                #expect(replay.snapshot == state)
            }
        }
        let scenario = CheckRequest<Machine>("temporalSafetyBoundary", checking: properties, deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "ConstraintBoundaryEvaluationFixtures.swift")
        let comparison = try NativeValidationRunner.check(scenario: scenario, rendered: rendered, maximumStates: 5)
        let expected: [String: ValidationVerdict] = ["BoundedState": .violated, "BoundedStep": .violated]
        try #require(comparison.report.properties == expected)
        let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: retained) }
        let persisted = try NativeValidationRunner.run(scenario: scenario, caseID: "temporal-safety-boundary", rendered: rendered,
            maximumStates: 5, to: retained)
        try #require(persisted.graphComplete && persisted.states == 3 && persisted.edges == 2)
        try #require(persisted.properties == expected)
        let graphOnly = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: 5)
        try #require(graphOnly.native.checks.properties == ["BoundedState": .unavailable, "BoundedStep": .unavailable])
        print("Semantic probe · temporal-safety-boundary · native=violated at x=3")
    }

    @Test("An already observed temporal safety failure survives a later stop", arguments: [false, true])
    func earlierProbeSurvivesStop(stopsOnInvariant: Bool) throws {
        typealias Machine = BoundaryProbeBeforeStop.Machine
        let initial = try Machine.makeMachine()
        let properties: Set<Machine.Property> = stopsOnInvariant ? [.BoundarySafe, .NoTwo] : [.BoundarySafe]
        let report = try initial.checkReport(properties: properties, checkDeadlock: false, maximumStates: 1)
        #expect(report.coverage.stopReason == (stopsOnInvariant ? .counterexample : .stateLimit))
        try #require(report.coverage.propertyResults[.BoundarySafe]?.observed == .violated)
        #expect(report.coverage.propertyResults[.BoundarySafe]?.temporalReason == .violatingSafetyPrefix)
        #expect(report.selectionSummary == .failed)
        #expect(report.description.contains(".probe →") && report.description.contains("x: 1"))
    }

    @Test("Pinned TLC checks state and action invariance on the excluded arrival", .enabled(if: pinnedTLCIsInstalled),
          arguments: ["BoundedState", "BoundedStep"])
    func configuredTLCBoundarySafety(property: String) throws {
        typealias Machine = TemporalSafetyAtBoundary.Machine
        let scenario = CheckRequest<Machine>("temporalSafetyBoundary", checking: [.BoundedState, .BoundedStep], deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "ConstraintBoundaryEvaluationFixtures.swift")
        let bundle = try rendered.tlaBundle(checking: [property], checkDeadlock: false)
        let result = try pinnedTLCRun(bundle: bundle, id: "temporal-safety-constraint-boundary-\(property)")
        try #require(result.outcome == .safetyViolation, "\(result.output)")
        try #require(result.output.contains(property + " is violated"), "\(result.output)")
        try requireExcludedTerminal(result.output, wireIntegers: bundle.usesConfiguredInt64)
        print("Semantic probe · temporal-safety-boundary · TLC=\(property) violated at x=3")
    }

    @Test("Both exhaustive clients retain a concrete temporal violation with no projected graph")
    func excludedOnlyStart() throws {
        typealias Machine = ExcludedInitialClaim.Machine
        let scenario = CheckRequest<Machine>("excludedInitial", checking: [.AlwaysSafe], deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "ConstraintBoundaryEvaluationFixtures.swift")
        let plain = try NativeValidationRunner.check(scenario: scenario, rendered: rendered, maximumStates: 3)
        #expect(plain.report.properties == ["AlwaysSafe": .violated])
        #expect(!plain.report.graphComplete)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let persisted = try NativeValidationRunner.run(scenario: scenario, caseID: "excluded-initial", rendered: rendered,
                                                        maximumStates: 3, to: destination)
        #expect(persisted.properties == plain.report.properties)
        #expect(!persisted.graphComplete)
        #expect(persisted.initialStates == 0 && persisted.states == 0 && persisted.edges == 0)
    }
}
