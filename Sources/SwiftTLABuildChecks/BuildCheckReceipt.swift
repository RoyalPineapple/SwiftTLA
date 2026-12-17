import Foundation
import SwiftTLA

public struct BuildCheckOrigin: Codable, Equatable, Sendable {
    public let runID: String
    public let toolVersions: [String: String]
    public let startedAt: Date

    public init(runID: String, toolVersions: [String: String], startedAt: Date = Date()) {
        self.runID = runID
        self.toolVersions = toolVersions
        self.startedAt = startedAt
    }

    var isValid: Bool {
        !runID.isEmpty && !toolVersions.isEmpty && toolVersions.allSatisfy { !$0.key.isEmpty && !$0.value.isEmpty }
            && startedAt.timeIntervalSinceReferenceDate.isFinite
    }
}

public enum BuildCheckStop: String, Codable, Sendable {
    case exhausted, counterexample, stateLimit

    init<M: StateMachine>(_ stop: CheckReport<M>.StopReason, machine: M.Type) {
        switch stop {
        case .exhausted: self = .exhausted
        case .counterexample: self = .counterexample
        case .stateLimit: self = .stateLimit
        }
    }

    var explanation: String {
        switch self {
        case .exhausted: "search exhausted"
        case .counterexample: "stopped on a counterexample"
        case .stateLimit: "state limit reached"
        }
    }
}

public enum BuildCheckExactIssue: Codable, Equatable, Sendable {
    case projectedSearch
    case fingerprintComparison
    case startsNotExhaustive(BuildCheckStartSelection)
    case searchStopped(BuildCheckStop)
    case traversalUnavailable
    case excludedCandidates
    case queueCapacityRejections(Int)
    case traversalDependentBehavior
    case propertiesNotSelected([String])
    case propertiesUndetermined([String])
    case deadlockNotSelected
    case deadlockUndetermined

    var explanation: String {
        switch self {
        case .projectedSearch: "search used VIEW"
        case .fingerprintComparison: "search compared 64-bit fingerprints"
        case .startsNotExhaustive(let selection): "all legal starts were not established (\(selection.rawValue))"
        case .searchStopped(let stop): stop.explanation
        case .traversalUnavailable: "traversal evidence is unavailable"
        case .excludedCandidates: "the traversal excluded candidates"
        case .queueCapacityRejections(let count): "a full message queue refused \(count == 1 ? "1 step" : "\(count) steps")"
        case .traversalDependentBehavior: "behavior may depend on traversal"
        case .propertiesNotSelected(let names): "missing selected properties \(names.joined(separator: ", "))"
        case .propertiesUndetermined(let names): "undetermined properties \(names.joined(separator: ", "))"
        case .deadlockNotSelected: "deadlock was not selected"
        case .deadlockUndetermined: "deadlock is undetermined"
        }
    }
}

public struct BuildCheckTraversal: Codable, Equatable, Sendable {
    public let identity: NativeSearchIdentity
    public let comparison: NativeStateComparison
    public let initialIdentities: Int
    public let distinctStates: Int
    public let retainedTransitions: Int
    public let excludedInitial: Int
    public let excludedSuccessors: Int
    public let excludedActions: Int
    public let excludedFrozen: Int
    public let viewOmittedSnapshots: Bool?
    public let fingerprintOmittedSnapshots: Bool?
    public let dependsOnTraversal: Bool
    public let queueCapacityRejections: Int?

    init(_ traversal: NativeTraversalCoverage) {
        identity = traversal.identity
        comparison = traversal.stateComparison
        initialIdentities = traversal.initialIdentities
        distinctStates = traversal.distinctStates
        retainedTransitions = traversal.retainedTransitions
        excludedInitial = traversal.exclusions.initialStateCandidates
        excludedSuccessors = traversal.exclusions.successorStateCandidates
        excludedActions = traversal.exclusions.actionCandidates
        excludedFrozen = traversal.exclusions.frozenCandidates
        viewOmittedSnapshots = traversal.viewOmittedSnapshots
        fingerprintOmittedSnapshots = traversal.fingerprintOmittedSnapshots
        dependsOnTraversal = traversal.checkingContextAccess.mayDependOnTraversal
        queueCapacityRejections = traversal.queueCapacityRejections
    }

    func matchesExactScope(_ scope: BuildCheckScope) -> Bool {
        identity == .fullSnapshot && comparison == .exact
            && initialIdentities > 0 && initialIdentities <= scope.startingCandidates
            && initialIdentities <= distinctStates && distinctStates <= scope.maximumStates && retainedTransitions >= 0
            && excludedInitial == 0 && excludedSuccessors == 0 && excludedActions == 0 && excludedFrozen == 0
            && !dependsOnTraversal && viewOmittedSnapshots != true && fingerprintOmittedSnapshots != true
            && (queueCapacityRejections ?? 0) == 0
    }
}

public struct BuildCheckFairness: Codable, Equatable, Sendable {
    public let name: String
    public let isStrong: Bool
    public let usesProjection: Bool
}

public enum BuildCheckFairnessResolution: String, Codable, Sendable {
    case notRequested, resolved, unavailable

    init(_ resolution: NativeFairnessResolution) {
        switch resolution {
        case .notRequested: self = .notRequested
        case .resolved: self = .resolved
        case .unavailable: self = .unavailable
        }
    }
}

public struct BuildCheckScope: Codable, Equatable, Sendable {
    public let stop: BuildCheckStop
    public let identity: NativeSearchIdentity
    public let comparison: NativeStateComparison?
    public let startingSelection: BuildCheckStartSelection
    public let enumeratesAllInitialStates: Bool
    public let startingCandidates: Int
    public let maximumStates: Int
    public let viewOperator: String?
    public let viewName: String?
    public let behavior: ModelBehavior
    public let selectedFairnessProfile: String?
    public let effectiveFairness: [BuildCheckFairness]?
    public let fairnessResolution: BuildCheckFairnessResolution
    public let queueCapacity: Int?
    public let traversal: BuildCheckTraversal?

    init<M: StateMachine>(_ coverage: CheckReport<M>.Coverage, machine: M.Type) {
        let context = coverage.context
        stop = .init(coverage.stopReason, machine: M.self)
        identity = coverage.searchIdentity
        comparison = coverage.stateComparison
        startingSelection = .init(context.startingSelection)
        enumeratesAllInitialStates = context.enumeratesAllInitialStates
        startingCandidates = coverage.startingCandidates
        maximumStates = coverage.maximumStates
        viewOperator = coverage.selectedViewOperator
        viewName = coverage.selectedViewName
        behavior = context.behavior
        selectedFairnessProfile = context.scenario?.selectedFairnessProfile
        effectiveFairness = coverage.effectiveFairness?.map {
            .init(name: $0.name, isStrong: $0.isStrong, usesProjection: $0.usesProjection)
        }
        fairnessResolution = .init(context.fairnessResolution)
        queueCapacity = context.pairQueueCapacity
        traversal = context.traversal.map(BuildCheckTraversal.init)
    }

    var supportsExactCompletion: Bool {
        stop == .exhausted && identity == .fullSnapshot && comparison == .exact
            && enumeratesAllInitialStates && startingSelection == .configuredCandidates && startingCandidates > 0
            && viewOperator == nil && viewName == nil && fairnessResolution != .unavailable
            && traversal?.matchesExactScope(self) == true
    }
}

public struct BuildCheckObservation: Codable, Equatable, Sendable {
    public let expected: ValidationExpectation
    public let observed: ValidationExpectation?
    public let reason: String?
}

public struct BuildCheckSourceLocation: Codable, Equatable, Sendable {
    public let file: String
    public let fileID: String
    public let line: Int
    public let column: Int
    public let endLine: Int
    public let endColumn: Int

    init(_ source: AuthoredBranchLocation) {
        file = source.file
        fileID = source.fileID
        line = source.line
        column = source.column
        endLine = source.endLine
        endColumn = source.endColumn
    }
}

public struct BuildCheckCounterexample: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public let action: String?
        public let state: String
        public let location: BuildCheckSourceLocation?
    }

    public let steps: [Step]
    public let publicSendReplay: Bool
}

public enum BuildCheckPolicy: String, Codable, Sendable {
    case warn, strict
}

public enum BuildCheckSeverity: String, Codable, Sendable {
    case success, warning, error
}

public struct BuildCheckDiagnostic: Equatable, Sendable {
    public let severity: BuildCheckSeverity
    public let message: String
    public let location: BuildCheckSourceLocation?

    public var xcodeDescription: String {
        let text = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        if let location, location.line > 0, location.column > 0, !location.file.isEmpty,
           !location.file.contains(where: \.isNewline) {
            return "\(location.file):\(location.line):\(location.column): \(severity.rawValue): \(text)"
        }
        return "\(severity.rawValue): \(text)"
    }
}

public struct BuildCheckDecision: Equatable, Sendable {
    public let severity: BuildCheckSeverity
    public let diagnostics: [BuildCheckDiagnostic]
}

/// Portable observations scoped to one invocation. Decode through the cache's matching checks before reuse.
public struct BuildCheckReceipt: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let request: BuildCheckRequest
    public let origin: BuildCheckOrigin
    public let scope: BuildCheckScope
    /// SHA-256 of the complete initial snapshots supplied to an exact exhausted traversal, when projection is available.
    public let startingPopulationDigest: String?
    public let properties: [String: BuildCheckObservation]
    public let deadlock: BuildCheckObservation?
    public let exactIssues: [BuildCheckExactIssue]
    public let propertyLocations: [String: BuildCheckSourceLocation]
    public let counterexample: BuildCheckCounterexample?
    public let summary: String

    public func decision(policy: BuildCheckPolicy) -> BuildCheckDecision {
        guard hasRequestedResults else {
            return .init(severity: .error, diagnostics: [
                .init(severity: .error, message: BuildCheckError.inconsistentReport.description, location: nil)
            ])
        }

        let actions = counterexample?.steps.compactMap(\.action) ?? []
        let trace = actions.isEmpty ? "" : " Trace: " + actions.joined(separator: " → ") + "."
        var errors: [BuildCheckDiagnostic] = []
        for name in properties.keys.sorted() {
            if let result = properties[name], let seen = result.observed, seen != result.expected {
                errors.append(.init(severity: .error,
                    message: "\(request.name): \(name) was \(seen.rawValue), expected \(result.expected.rawValue)." + trace,
                    location: propertyLocations[name]))
            }
        }
        if let deadlock, let seen = deadlock.observed, seen != deadlock.expected {
            errors.append(.init(severity: .error,
                message: "\(request.name): deadlock freedom was \(seen.rawValue), expected \(deadlock.expected.rawValue)." + trace,
                location: nil))
        }
        if !errors.isEmpty { return .init(severity: .error, diagnostics: errors) }
        if exactIssues.isEmpty && scope.supportsExactCompletion
            && properties.values.allSatisfy({ $0.observed != nil }) && (deadlock == nil || deadlock?.observed != nil) {
            return .init(severity: .success, diagnostics: [])
        }
        let severity: BuildCheckSeverity = policy == .strict ? .error : .warning
        let reasons = exactIssues.map(\.explanation)
        let detail = reasons.isEmpty ? "exact completion evidence is incomplete" : reasons.joined(separator: "; ")
        let message = "\(request.name): \(detail). \(summary)"
        return .init(severity: severity, diagnostics: [.init(severity: severity, message: message, location: nil)])
    }

    var hasRequestedResults: Bool {
        schemaVersion == 1 && origin.isValid && scope.maximumStates == request.maximumStates
            && (!request.properties.isEmpty || request.deadlock != nil)
            && properties.mapValues(\.expected) == request.properties && deadlock?.expected == request.deadlock
    }

    func matchesCache(request expected: BuildCheckRequest, toolVersions: [String: String]) -> Bool {
        hasRequestedResults && request == expected && origin.toolVersions == toolVersions
            && request.hasStableCacheInputs && request.stateComparison == .exact
            && scope.supportsExactCompletion && scope.behavior == request.scenarioScope.behavior
            && scope.startingSelection == request.scenarioScope.startingSelection && request.scenarioScope.enumeratesAllInitialStates
            && !request.scenarioScope.usesView && scope.selectedFairnessProfile == request.scenarioScope.fairnessProfile
            && startingPopulationDigest?.utf8.count == 64 && exactIssues.isEmpty && counterexample == nil
            && properties.values.allSatisfy { $0.expected == .satisfied && $0.observed == .satisfied }
            && (deadlock.map { $0.expected == .satisfied && $0.observed == .satisfied } ?? true)
    }
}
