import SwiftTLA

public struct BuildCheckRun: Sendable {
    public let receipt: BuildCheckReceipt
    // Only the fresh path with the checker's ExactCompletion can supply a reusable receipt.
    let cacheableReceipt: BuildCheckReceipt?
}

/// Runs an explicitly selected check in an already compiled host executable.
public enum BuildCheck {
    @available(iOS, unavailable, message: "Run build checks in a separate host executable.")
    public static func run<S: ModelValidationScenario>(
        request: BuildCheckRequest, scenario: S, origin: BuildCheckOrigin
    ) throws -> BuildCheckRun where S.Machine: PublicDispatchMachine {
        try request.validate(scenario: scenario)
        guard origin.isValid else { throw BuildCheckError.invalidOrigin }

        let report = try scenario.checkReport(maximumStates: request.maximumStates, stateComparison: request.stateComparison)
        let coverage = report.coverage
        guard report.checking.properties == scenario.checking.properties,
              report.checking.checkDeadlock == scenario.checking.checkDeadlock,
              coverage.propertyResults.keys.count == request.properties.count,
              coverage.deadlockResult?.expected == request.deadlock else { throw BuildCheckError.inconsistentReport }

        let names = scenario.formalPropertyNames
        let observations = try observations(coverage, machine: S.Machine.self, names: names)
        let locations = S.Machine.authoredInvariantLocations.reduce(into: [String: BuildCheckSourceLocation]()) { values, entry in
            if let name = names[entry.key], request.properties[name] != nil {
                values[name] = .init(entry.value)
            }
        }
        let evidence = coverage.exactExplorationEvidence(requiring: scenario.checking.properties,
                                                         checkDeadlock: scenario.checking.checkDeadlock)
        let issues: [BuildCheckExactIssue]
        let completed: Bool
        switch evidence {
        case .complete:
            issues = []
            completed = true
        case .insufficient(let reasons):
            issues = reasons.map { issue($0, machine: S.Machine.self, names: names) }
            completed = false
        }
        let startingPopulationDigest: String? = if completed, case .exhausted(let graph) = report.outcome {
            try? BuildCheckPopulation.digest(report.startingSnapshots.map { try graph.formalProjection(of: $0) })
        } else {
            nil
        }

        let receipt = BuildCheckReceipt(schemaVersion: 1, request: request, origin: origin,
            scope: .init(coverage, machine: S.Machine.self), startingPopulationDigest: startingPopulationDigest, properties: observations,
            deadlock: coverage.deadlockResult.flatMap { result in
                result.expected.map { .init(expected: $0, observed: result.observed, reason: nil) }
            }, exactIssues: issues, propertyLocations: locations, counterexample: counterexample(report, starts: scenario.initialMachines),
            summary: coverage.oneLineSummary)
        guard receipt.hasRequestedResults else { throw BuildCheckError.inconsistentReport }
        let canCache = completed && receipt.matchesCache(request: request, toolVersions: origin.toolVersions)
        return .init(receipt: receipt, cacheableReceipt: canCache ? receipt : nil)
    }

    private static func observations<M: StateMachine>(
        _ coverage: CheckReport<M>.Coverage, machine: M.Type, names: [M.Property: String]
    ) throws -> [String: BuildCheckObservation] {
        var results: [String: BuildCheckObservation] = [:]
        for (property, result) in coverage.propertyResults {
            guard let name = names[property], let expected = result.expected,
                  results.updateValue(.init(expected: expected, observed: result.observed,
                    reason: result.temporalReason?.rawValue ?? result.refinementUnavailableReason?.rawValue),
                    forKey: name) == nil else { throw BuildCheckError.inconsistentReport }
        }
        return results
    }

    private static func issue<M: StateMachine>(
        _ reason: CheckReport<M>.ExactExplorationUnmetReason, machine: M.Type, names: [M.Property: String]
    ) -> BuildCheckExactIssue {
        switch reason {
        case .projectedSearch: .projectedSearch
        case .fingerprintComparison: .fingerprintComparison
        case .startsNotExhaustive(let selection): .startsNotExhaustive(.init(selection))
        case .searchStopped(let stop): .searchStopped(.init(stop, machine: M.self))
        case .traversalUnavailable: .traversalUnavailable
        case .excludedCandidates: .excludedCandidates
        case .queueCapacityRejections(let count): .queueCapacityRejections(count)
        case .traversalDependentBehavior: .traversalDependentBehavior
        case .propertiesNotSelected(let properties): .propertiesNotSelected(properties.compactMap { names[$0] }.sorted())
        case .propertiesUndetermined(let properties): .propertiesUndetermined(properties.compactMap { names[$0] }.sorted())
        case .deadlockNotSelected: .deadlockNotSelected
        case .deadlockUndetermined: .deadlockUndetermined
        }
    }

    private static func counterexample<M: PublicDispatchMachine>(
        _ report: CheckReport<M>, starts: () throws -> [M]
    ) -> BuildCheckCounterexample? {
        guard case .counterexample(let witness) = report.outcome else { return nil }
        let source = witness.configurationSource
        let start = if source.snapshot == witness.trace.first?.state {
            Optional(source)
        } else {
            try? starts().first { $0.snapshot == witness.trace.first?.state && $0.hasSameConfiguration(as: source) }
        }
        let replay = start.flatMap { try? witness.replay(from: $0) }
        let steps = witness.trace.enumerated().map { index, step in
            let action = step.action.map { action in
                (try? source.formalCall(for: action).description) ?? String(describing: action)
            }
            return BuildCheckCounterexample.Step(action: action,
                state: (try? source.describeForReport(step.state)) ?? String(describing: step.state),
                location: witness.branch(at: index).map(BuildCheckSourceLocation.init))
        }
        return .init(steps: steps, publicSendReplay: replay?.publicSendEvidence != nil)
    }
}
