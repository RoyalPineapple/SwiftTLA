@_spi(Checking) import SwiftTLA
import Testing

struct NativeReportOutcomeTests {
    private typealias Scenario = NativeReportOutcomeScenario

    @Test("An exhausted search reports each selected invariant and names the omitted one")
    func reportsExhaustedSelection() throws {
        let report = try Scenario().checkReport(maximumStates: 2)
        let coverage = report.coverage
        #expect(coverage.stopReason == .exhausted)
        #expect(report.startingSnapshots.map(\.state.value) == [0])
        #expect(coverage.context.traversal?.distinctStates == 2)
        #expect(coverage.propertyResults[.WithinLimit]?.observed == .satisfied)
        #expect(coverage.propertyResults[.WithinLimit]?.expected == .satisfied)
        #expect(coverage.propertyResults[.Nonnegative]?.observed == .satisfied)
        #expect(coverage.propertyResults[.StillAtStart] == nil)
        #expect(coverage.omittedProperties == [.StillAtStart])
        #expect(coverage.deadlockResult == nil)
        #expect(coverage.unavailabilityReason(for: .WithinLimit) == nil)
        #expect(coverage.unavailabilityReason(for: .StillAtStart) == nil)
        #expect(coverage.selectionSummary == .metWithinScope)
        #expect(coverage.oneLineSummary.hasPrefix("Selected checks held"))
        #expect(coverage.oneLineSummary.contains("search exhausted within 2-state limit"))
    }

    @Test("An invariant finding settles the selected violation and leaves the other requirements unresolved")
    func invariantStopWithholdsOtherVerdicts() throws {
        for expected in [ValidationExpectation.satisfied, .violated] {
            let scenario = Scenario(safeThrough: 0, expectedInvariant: expected)
            let report = try scenario.checkReport(maximumStates: 2)
            let coverage = report.coverage
            #expect(coverage.stopReason == .counterexample)
            #expect(report.startingSnapshots.map(\.state.value) == [0])
            #expect(coverage.propertyResults[.WithinLimit]?.observed == .violated)
            #expect(coverage.propertyResults[.WithinLimit]?.expected == expected)
            #expect(coverage.propertyResults[.Nonnegative]?.observed == nil)
            #expect(coverage.propertyResults[.Nonnegative]?.expected == .satisfied)
            #expect(coverage.unavailabilityReason(for: .Nonnegative) == .stoppedOnCounterexample)
            #expect(coverage.omittedProperties == [.StillAtStart])
            #expect(coverage.selectionSummary == (expected == .violated ? .undetermined : .failed))
            guard case .counterexample(let witness) = report.outcome else {
                Issue.record("Expected an invariant counterexample")
                continue
            }
            #expect(witness.violations == [.invariant(.WithinLimit)])
            #expect(witness.trace.map(\.state.state.value) == [0, 1])
        }
    }

    @Test("Assumption rejection throws its own error type")
    func preservesTypedFailures() throws {
        let rejected = Scenario(allowsRun: false)
        #expect(try rejected.initialMachines().map(\.snapshot.state.value) == [0])
        #expect(throws: ExplorationError.assumptionViolated) {
            try rejected.checkReport(maximumStates: 2)
        }
    }

    @Test("Only an observed frontier limit produces an incomplete check report")
    func distinguishesOuterBudgetFromConstraintError() throws {
        let initial = ExplorationDriverProbe(snapshot: .root, includesReturn: false)
        let report = try initial.checkReport(properties: [.allowed], checkDeadlock: false, maximumStates: 1)
        #expect(report.coverage.stopReason == .stateLimit)
        #expect(report.coverage.context.traversal?.distinctStates == 1)
        #expect(report.coverage.propertyResults[.allowed]?.observed == nil)
        #expect(report.description.contains("another distinct state exceeded the 1-state limit"))

        var brokenConstraint = initial
        brokenConstraint.constraintFailureAtMiddle = 1
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try brokenConstraint.checkReport(properties: [.allowed], checkDeadlock: false, maximumStates: 1)
        }
    }

    @Test("The concise summary preserves observed success when violations were expected")
    func reportsAnUnexpectedHold() throws {
        let report = try Scenario(expectedInvariant: .violated).checkReport(maximumStates: 2)
        let coverage = report.coverage
        #expect(coverage.stopReason == .exhausted)
        #expect(coverage.selectionSummary == .failed)
        #expect(coverage.propertyResults[.WithinLimit]?.observed == .satisfied)
        #expect(coverage.propertyResults[.WithinLimit]?.expected == .violated)
        #expect(coverage.oneLineSummary.hasPrefix("Property held"))
        #expect(coverage.oneLineSummary.contains("omitted deadlock, public action expectations"))
        #expect(coverage.oneLineSummary.hasSuffix("selected requirements FAILED"))
    }

    @Test("An unselected deadlock check stays distinct from a selected but unfinished check")
    func disclosesOmittedChecksAtTheLimit() throws {
        let initial = ExplorationDriverProbe(snapshot: .root, includesReturn: false)
        let omitted = try initial.checkReport(properties: [.allowed], checkDeadlock: false, maximumStates: 1)
        let interrupted = try initial.checkReport(properties: [.allowed], checkDeadlock: true, maximumStates: 1)

        #expect(omitted.coverage.stopReason == .stateLimit)
        #expect(omitted.coverage.deadlockResult == nil)
        #expect(omitted.coverage.deadlockUnavailabilityReason == nil)
        #expect(omitted.coverage.oneLineSummary.contains("omitted deadlock, public action expectations"))
        #expect(omitted.description.contains("deadlock checking off"))

        #expect(interrupted.coverage.stopReason == .stateLimit)
        #expect(interrupted.coverage.deadlockResult?.observed == nil)
        #expect(interrupted.coverage.deadlockUnavailabilityReason == .stateLimit)
        #expect(interrupted.coverage.unavailabilityReason(for: .allowed) == .stateLimit)
        #expect(interrupted.coverage.deadlockResult?.expected == .satisfied)
        #expect(interrupted.coverage.oneLineSummary.contains("omitted public action expectations"))
        #expect(!interrupted.coverage.oneLineSummary.contains("omitted deadlock"))
        #expect(interrupted.description.contains("Deadlock  UNDETERMINED"))
    }
}
