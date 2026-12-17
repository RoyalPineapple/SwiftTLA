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
    case startsNotExhaustive(NativeStartingSelection)
    case searchStopped(BuildCheckStop)
    case traversalUnavailable
    case excludedCandidates
    case queueCapacityRejections(Int)
    case traversalDependentBehavior
    case propertiesNotSelected([String])
    case propertiesUndetermined([String])
    case deadlockNotSelected
    case deadlockUndetermined
    case fairnessUnavailable
    case stateLimitIgnored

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
        case .fairnessUnavailable: "the scenario's fairness could not be evaluated"
        case .stateLimitIgnored: "the search visited more states than the limit allows"
        }
    }
}

public struct BuildCheckTraversal: Codable, Equatable, Sendable {
    public let identity: NativeSearchIdentity
    public let comparison: NativeStateComparison
    public let initialIdentities: Int
    public let distinctStates: Int
    public let retainedTransitions: Int
    public let exclusions: NativeConstraintExclusions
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
        exclusions = traversal.exclusions
        viewOmittedSnapshots = traversal.viewOmittedSnapshots
        fingerprintOmittedSnapshots = traversal.fingerprintOmittedSnapshots
        dependsOnTraversal = traversal.checkingContextAccess.mayDependOnTraversal
        queueCapacityRejections = traversal.queueCapacityRejections
    }
}

public struct BuildCheckScope: Codable, Equatable, Sendable {
    public let stop: BuildCheckStop
    public let identity: NativeSearchIdentity
    public let comparison: NativeStateComparison?
    public let startingSelection: NativeStartingSelection
    public let enumeratesAllInitialStates: Bool
    public let startingCandidates: Int
    public let maximumStates: Int
    public let viewOperator: String?
    public let viewName: String?
    public let behavior: ModelBehavior
    public let selectedFairnessProfile: String?
    public let traversal: BuildCheckTraversal?

    init<M: StateMachine>(_ coverage: CheckReport<M>.Coverage, machine: M.Type) {
        let context = coverage.context
        stop = .init(coverage.stopReason, machine: M.self)
        identity = coverage.searchIdentity
        comparison = coverage.stateComparison
        startingSelection = context.startingSelection
        enumeratesAllInitialStates = context.enumeratesAllInitialStates
        startingCandidates = coverage.startingCandidates
        maximumStates = coverage.maximumStates
        viewOperator = coverage.selectedViewOperator
        viewName = coverage.selectedViewName
        behavior = context.behavior
        selectedFairnessProfile = context.scenario?.selectedFairnessProfile
        traversal = context.traversal.map(BuildCheckTraversal.init)
    }

    /// Whether a stored receipt still describes the exact search that earned it.
    /// A stored receipt has no `CheckReport` to ask. A fresh one is judged by its `exactIssues` alone.
    var describesExactSearch: Bool {
        guard stop == .exhausted, identity == .fullSnapshot, comparison == .exact, enumeratesAllInitialStates,
              startingSelection == .configuredCandidates, viewOperator == nil, viewName == nil, let traversal else { return false }
        let excluded = traversal.exclusions
        return traversal.identity == identity && traversal.comparison == comparison
            && traversal.initialIdentities > 0 && traversal.initialIdentities <= startingCandidates
            && traversal.initialIdentities <= traversal.distinctStates && traversal.distinctStates <= maximumStates
            && traversal.retainedTransitions >= 0 && !traversal.dependsOnTraversal
            && excluded.initialStateCandidates == 0 && excluded.successorStateCandidates == 0
            && excluded.actionCandidates == 0 && excluded.frozenCandidates == 0 && (traversal.queueCapacityRejections ?? 0) == 0
            && traversal.viewOmittedSnapshots != true && traversal.fingerprintOmittedSnapshots != true
    }
}

public struct BuildCheckObservation: Codable, Equatable, Sendable {
    public let expected: ValidationExpectation
    public let observed: ValidationExpectation?
    public let reason: String?
}

public struct BuildCheckCounterexample: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public let action: String?
        public let state: String
        public let location: AuthoredBranchLocation?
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
    public let location: AuthoredBranchLocation?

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

/// Portable observations scoped to one invocation. A decoded receipt is a record. Only a `BuildCheckResult` judges a build.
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
    public let propertyLocations: [String: AuthoredBranchLocation]
    public let counterexample: BuildCheckCounterexample?
    public let summary: String

    var hasRequestedResults: Bool {
        schemaVersion == 1 && origin.isValid && scope.maximumStates == request.maximumStates
            && (!request.properties.isEmpty || request.deadlock != nil)
            && properties.mapValues(\.expected) == request.properties && deadlock?.expected == request.deadlock
    }

    func matchesCache(request expected: BuildCheckRequest, toolVersions: [String: String]) -> Bool {
        hasRequestedResults && request == expected && origin.toolVersions == toolVersions
            && request.hasStableCacheInputs && request.stateComparison == .exact
            && scope.describesExactSearch && scope.behavior == request.scenarioScope.behavior
            && scope.startingSelection == request.scenarioScope.startingSelection && request.scenarioScope.enumeratesAllInitialStates
            && !request.scenarioScope.usesView && scope.selectedFairnessProfile == request.scenarioScope.fairnessProfile
            && startingPopulationDigest?.utf8.count == 64 && exactIssues.isEmpty && counterexample == nil
            && properties.values.allSatisfy { $0.expected == .satisfied && $0.observed == .satisfied }
            && (deadlock.map { $0.expected == .satisfied && $0.observed == .satisfied } ?? true)
    }
}
