import Foundation

public enum TemporalAnalysisStatus: Equatable, Sendable {
    case satisfied
    case violated
    case unavailable
    /// No reachable infinite behavior meets the selected fairness conditions.
    case vacuous
}

public enum TemporalDiagnosticReason: String, Equatable, Sendable {
    case satisfied
    case violatingSafetyPrefix = "violating-safety-prefix"
    case noFairBehavior = "no-fair-behavior"
    case violatingFairLasso = "violating-fair-lasso"
    case missingInitialStateIdentity = "missing-initial-state-identity"
    case invalidGraphTopology = "invalid-graph-topology"
    case incompleteExploration = "incomplete-exploration"
    case viewOmittedSnapshots = "view-omitted-snapshots"
    case fingerprintOmittedSnapshots = "fingerprint-omitted-snapshots"
    case traversalContext = "traversal-context"
    case fairnessUnavailable = "fairness-unavailable"
    case unknownAction = "unknown-action"
}

public struct FairLassoWitness<State: Hashable & Sendable, Action: Equatable & Sendable>: Equatable, Sendable {
    public let prefix: [State]
    public let cycle: [State]
    public let prefixActions: [Action]
    public let cycleActions: [Action]

    package init(
        prefix: [State],
        cycle: [State],
        prefixActions: [Action],
        cycleActions: [Action]
    ) {
        self.prefix = prefix
        self.cycle = cycle
        self.prefixActions = prefixActions
        self.cycleActions = cycleActions
    }
}

/// A finite state or action invariant violation in the checked graph.
public struct TemporalSafetyPrefix<State: Hashable & Sendable, Action: Equatable & Sendable>: Equatable, Sendable {
    public let states: [State]
    public let actions: [Action]
    /// A concrete probe reached the failing arrival without admitting it to the retained graph.
    public let isOutsideRetainedGraph: Bool

    package init(states: [State], actions: [Action], isOutsideRetainedGraph: Bool = false) {
        self.states = states
        self.actions = actions
        self.isOutsideRetainedGraph = isOutsideRetainedGraph
    }
}

public struct TemporalAnalysis<State: Hashable & Sendable, Action: Equatable & Sendable>: Equatable, Sendable {
    public let status: TemporalAnalysisStatus
    public let reason: TemporalDiagnosticReason
    public let witness: FairLassoWitness<State, Action>?
    public let safetyPrefix: TemporalSafetyPrefix<State, Action>?
    public let enabledActions: [String: [State: Bool]]
    public let fairComponents: [Set<State>]
    public let rejectedComponents: [Set<State>]
    /// For a conjunction of claims, one per id, the position of the claim this analysis is about.
    public let conjunct: Int?

    public init(
        status: TemporalAnalysisStatus,
        reason: TemporalDiagnosticReason,
        witness: FairLassoWitness<State, Action>? = nil,
        safetyPrefix: TemporalSafetyPrefix<State, Action>? = nil,
        enabledActions: [String: [State: Bool]] = [:],
        fairComponents: [Set<State>] = [],
        rejectedComponents: [Set<State>] = [],
        conjunct: Int? = nil
    ) {
        self.conjunct = conjunct
        self.status = status
        self.reason = reason
        self.witness = witness
        self.safetyPrefix = safetyPrefix
        self.enabledActions = enabledActions
        self.fairComponents = fairComponents
        self.rejectedComponents = rejectedComponents
    }

    package func map<NewState: Hashable & Sendable, NewAction: Equatable & Sendable>(
        state: (State) throws -> NewState,
        action: (Action) throws -> NewAction
    ) rethrows -> TemporalAnalysis<NewState, NewAction> {
        func values(_ source: [State: Bool]) throws -> [NewState: Bool] {
            try Dictionary(uniqueKeysWithValues: source.map { (try state($0.key), $0.value) })
        }
        return try .init(
            status: status, reason: reason,
            witness: witness.map { trace in
                try .init(prefix: trace.prefix.map(state), cycle: trace.cycle.map(state),
                    prefixActions: trace.prefixActions.map(action), cycleActions: trace.cycleActions.map(action))
            },
            safetyPrefix: safetyPrefix.map { prefix in
                try .init(states: prefix.states.map(state), actions: prefix.actions.map(action),
                    isOutsideRetainedGraph: prefix.isOutsideRetainedGraph)
            },
            enabledActions: enabledActions.mapValues(values),
            fairComponents: fairComponents.map { try Set($0.map(state)) },
            rejectedComponents: rejectedComponents.map { try Set($0.map(state)) },
            conjunct: conjunct
        )
    }

    /// This analysis as the result of the claim at `position` of a conjunction, or of the whole claim for `nil`.
    package func at(_ position: Int?) -> Self {
        .init(status: status, reason: reason, witness: witness, safetyPrefix: safetyPrefix, enabledActions: enabledActions,
            fairComponents: fairComponents, rejectedComponents: rejectedComponents, conjunct: position)
    }
}

package struct GraphEdge<State: Hashable & Sendable, Action: Hashable & Sendable>: Hashable, Sendable {
    package let source: State
    package let action: Action?
    package let target: State
}

extension TemporalAnalysisStatus {
    var authored: TemporalStatus {
        switch self {
        case .satisfied: .satisfied
        case .violated: .violated
        case .vacuous: .vacuous
        case .unavailable: .unavailable
        }
    }
}
