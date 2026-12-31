@_spi(Checking) import SwiftTLA
import Testing

struct ConstrainedFairnessTests {
    @Test("State invariance checks the initial state even when no fair behavior survives")
    func checksFalseInitialState() throws {
        let machine = try ConstrainedFairIncrement(configuredWith: .init())
        let report = try machine.checkReport(properties: [.negative], checkDeadlock: false, maximumStates: 10)
        #expect(report.propertyResults[.negative]?.observed == .violated)
        #expect(report.selectionSummary == .failed)
        guard case .counterexample(let violation) = report.outcome else {
            Issue.record("Expected the initial safety failure to stop checking before fairness")
            return
        }
        #expect(violation.violations == [.invariant(.negative)])
        #expect(violation.trace.map(\.state) == [machine.snapshot])
        #expect(violation.trace.map(\.action) == [nil])

        // Exhaustive exploration must independently retain the same finite evidence.
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10,
            checking: .init(properties: [.negative], checkDeadlock: false))
        let result = try #require(graph.temporalResults[.negative])
        #expect(result.reason == .violatingSafetyPrefix)
        #expect(result.safetyPrefix?.states == [machine.snapshot])
        #expect(result.safetyPrefix?.actions.isEmpty == true)
        #expect(result.witness == nil)
    }

    @Test("An empty fair population cannot meet an eventuality requirement")
    func doesNotCreditEmptyFairPopulation() throws {
        let machine = try ConstrainedFairIncrement(configuredWith: .init())
        let report = try machine.checkReport(properties: [.eventuallyHundred], checkDeadlock: false, maximumStates: 10)
        #expect(report.propertyResults[.eventuallyHundred]?.observed != .satisfied)
        try #require(report.selectionSummary == .undetermined)
        try #require(report.coverage.propertyResults[.eventuallyHundred]?.temporalReason == .noFairBehavior)
        #expect(report.coverage.oneLineSummary.contains("No reachable fair behavior"))
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the complete constrained graph")
            return
        }
        let result = try #require(graph.temporalResults[.eventuallyHundred])
        try #require(result.status == .vacuous)
        #expect(result.witness == nil && result.safetyPrefix == nil)
        print("Semantic probe · constrained-fairness · temporal=vacuous")
    }

    @Test("Sampling preserves the initial safety failure without a fair lasso")
    func reportsSampledSafetyFailure() throws {
        let machine = try ConstrainedFairIncrement(configuredWith: .init())
        var generator = SystemRandomNumberGenerator()
        let result = try MachineSimulator.run(initialMachines: [machine], maximumDepth: 3,
            checking: .init(properties: [.negative], checkDeadlock: false), using: &generator)
        guard case .counterexample(let violation) = result else {
            Issue.record("Expected a finite safety counterexample")
            return
        }
        #expect(violation.violations == [.invariant(.negative)])
        #expect(violation.trace.map(\.state) == [machine.snapshot])
    }
}
