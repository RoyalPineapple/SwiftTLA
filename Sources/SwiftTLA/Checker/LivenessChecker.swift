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

/// Bounded liveness checking over `[][Next]_vars` behaviors.
///
/// Every reachable state has an implicit stutter edge. Fairness uses only
/// explicit named-action transitions that change the fairness projection.
package struct LivenessChecker<State: Hashable & Sendable, Action: Hashable & Sendable, Scope: Hashable & Sendable>: Sendable {
    package let states: Set<State>
    package let transitions: [State: [GraphEdge<State, Action>]]
    package let matches: @Sendable (Action, Scope) -> Bool
    package let changes: @Sendable (State, State, Scope) -> Bool
    package let actionOrder: @Sendable (Action, Action) -> Bool
    package let stateOrder: @Sendable (State, State) -> Bool
    private let edgeOrder: @Sendable (GraphEdge<State, Action>, GraphEdge<State, Action>) -> Bool
    private let traversal: LivenessTraversal<State, Action>
    private let fairness: [(scope: Scope, isStrong: Bool)]
    private let enabled: [Scope: [State: Bool]]
    /// For each source state, whether each of its explicit edges takes each fairness condition's action: edge by edge
    /// in `transitions` order, and within an edge condition by condition in `fairness` order. Every component verdict
    /// and every fair-cycle search reads these, so they are worked out once here rather than on every pass.
    private let takes: [State: [Bool]]
    /// Whether the counterexample search passes over a cycle root that cannot give the preferred counterexample. The
    /// counterexample is the same either way; tests turn it off to compare against asking every root.
    package var skipsRootsThatCannotWin = true

    package init(
        states: Set<State>,
        transitions: [State: [GraphEdge<State, Action>]],
        fairness: [(scope: Scope, isStrong: Bool)],
        matches: @escaping @Sendable (Action, Scope) -> Bool,
        changes: @escaping @Sendable (State, State, Scope) -> Bool = { before, after, _ in before != after },
        actionOrder: @escaping @Sendable (Action, Action) -> Bool,
        stateOrder: @escaping @Sendable (State, State) -> Bool,
        enabledness: [Scope: [State: Bool]]? = nil
    ) {
        self.states = states
        self.transitions = transitions
        self.fairness = fairness
        self.matches = matches
        self.changes = changes
        self.actionOrder = actionOrder
        self.stateOrder = stateOrder
        let edgeOrder: @Sendable (GraphEdge<State, Action>, GraphEdge<State, Action>) -> Bool = { lhs, rhs in
            if Self.graphActionOrder(lhs.action, rhs.action, by: actionOrder) { return true }
            if Self.graphActionOrder(rhs.action, lhs.action, by: actionOrder) { return false }
            return stateOrder(lhs.target, rhs.target)
        }
        self.edgeOrder = edgeOrder
        traversal = .init(states: states, transitions: transitions, orderedBy: edgeOrder)
        takes = fairness.isEmpty ? [:] : transitions.mapValues { edges in
            edges.flatMap { edge in
                fairness.map { condition in
                    guard let action = edge.action else { return false }
                    return matches(action, condition.scope) && changes(edge.source, edge.target, condition.scope)
                }
            }
        }
        enabled = enabledness ?? Dictionary(uniqueKeysWithValues: Set(fairness.map(\.scope)).map { scope in
            let values = Dictionary(uniqueKeysWithValues: states.map { state in
                let isEnabled = (transitions[state] ?? []).contains { edge in
                    guard let action = edge.action else { return false }
                    return matches(action, scope) && changes(state, edge.target, scope)
                }
                return (state, isEnabled)
            })
            return (scope, values)
        })
    }

    private func invalidGraph(initialStates: [State], isComplete: Bool) -> TemporalDiagnosticReason? {
        let initialsValid = isComplete && !initialStates.isEmpty && initialStates.allSatisfy { states.contains($0) }
        let topologyValid = initialsValid && transitions.allSatisfy { source, transitions in
            states.contains(source) && transitions.allSatisfy { states.contains($0.target) }
        }
        let actionsValid = topologyValid && hasValidActions()
        return switch TemporalPolicy.graphFailure(complete: isComplete, initials: initialsValid, topology: topologyValid, actions: actionsValid) {
        case .none: nil
        case .incomplete: .incompleteExploration
        case .initials: .missingInitialStateIdentity
        case .topology: .invalidGraphTopology
        case .actions: .unknownAction
        }
    }

    package func analyze(
        _ property: TemporalCondition<@Sendable (State, State) throws -> Bool>,
        initialStates: [State],
        isComplete: Bool = true,
        checkSafetyPrefixes: Bool = false,
        fairnessAvailable: Bool = true,
        renderScope: (Scope) throws -> String
    ) throws -> TemporalAnalysis<State, Action?> {
        if let reason = invalidGraph(initialStates: initialStates, isComplete: isComplete) {
            return .init(status: .unavailable, reason: reason)
        }
        let reachable = try traversal.reachable(from: initialStates)
        // Only a reachable component can supply a behavior from these roots. With no
        // fairness, implicit stuttering supplies a behavior from every admitted root.
        var population: (fair: [Set<State>], rejected: [Set<State>])?
        func fullPopulation() throws -> (fair: [Set<State>], rejected: [Set<State>]) {
            if let population { return population }
            let result = try fairComponents(in: reachable, fairness: fairness, enabled: enabled)
            population = result
            return result
        }
        func check(_ condition: TemporalCondition<@Sendable (State, State) throws -> Bool>) throws
            -> TemporalAnalysis<State, Action?> {
            switch TemporalPolicy.route(condition.policyKind, safetyPrefixes: checkSafetyPrefixes, fairnessAvailable: fairnessAvailable) {
            case .safetyPrefix:
                guard case .always(let predicate) = condition else { preconditionFailure("Expected an always predicate") }
                return try analyzeSafetyPrefix(predicate, initialStates: initialStates, reachable: reachable)
            case .fairTransition:
                guard case .always(let predicate) = condition else { preconditionFailure("Expected an always predicate") }
                return try analyzeAlwaysTransition(predicate, initialStates: initialStates, reachable: reachable,
                    components: fullPopulation(), renderScope: renderScope)
            case .conjunction:
                guard case .all(let conditions) = condition else { preconditionFailure("Expected a conjunction") }
                var pending: TemporalAnalysis<State, Action?>?
                for (position, condition) in conditions.enumerated() {
                    let result = try check(condition).at(position)
                    switch TemporalPolicy.select(previous: pending?.status.policyStatus ?? .none,
                        child: result.status.policyStatus, conditional: false) {
                    case .stop: return result
                    case .replace: pending = result
                    case .keep: break
                    }
                }
                if let pending { return pending }
                switch TemporalPolicy.conjunctionCompletion(safetyPrefixes: checkSafetyPrefixes, fairnessAvailable: fairnessAvailable) {
                case .safetyPrefix: return TemporalPolicy.Status.satisfied.analysis()
                case .unavailable: return TemporalPolicy.Status.unavailable.analysis()
                case .fairTransition: break
                default: preconditionFailure("Unexpected empty conjunction policy")
                }
                let components = try fullPopulation()
                let verdict = TemporalPolicy.nonviolating(safetyPrefixes: checkSafetyPrefixes,
                    fairnessAvailable: fairnessAvailable, hasBehavior: !components.fair.isEmpty)
                let analysis: TemporalAnalysis<State, Action?> = verdict.analysis()
                return .init(status: analysis.status, reason: analysis.reason,
                    enabledActions: try renderedEnabledness(enabled, renderScope: renderScope),
                    fairComponents: components.fair, rejectedComponents: components.rejected)
            case .conditional:
                guard case .conditional(let predicate, let yes, let no) = condition else { preconditionFailure("Expected a conditional") }
                var yesStates: [State] = []
                var noStates: [State] = []
                for state in initialStates {
                    if try predicate(state, state) { yesStates.append(state) } else { noStates.append(state) }
                }
                var passing: TemporalAnalysis<State, Action?>?
                for (branch, roots) in [(yes, yesStates), (no, noStates)] where !roots.isEmpty {
                    // TLC treats a conditional enclosing a temporal formula as one temporal obligation.
                    let result = try analyze(branch, initialStates: roots, renderScope: renderScope)
                    switch TemporalPolicy.select(previous: passing?.status.policyStatus ?? .none,
                        child: result.status.policyStatus, conditional: true) {
                    case .stop: return result
                    case .replace: passing = result
                    case .keep: break
                    }
                }
                return passing ?? TemporalPolicy.witnessResult(hasWitness: false, hasBehavior: false).analysis()
            case .lasso:
                let hasFairBehavior: Bool
                switch TemporalPolicy.behavior(rootsExist: !initialStates.isEmpty, fairnessEmpty: fairness.isEmpty) {
                case .absent: hasFairBehavior = false
                case .stuttering: hasFairBehavior = true
                case .components: hasFairBehavior = try !fullPopulation().fair.isEmpty
                }
                return try analyzeLiveness(condition, initialStates: initialStates, reachable: reachable,
                    hasFairBehavior: hasFairBehavior, renderScope: renderScope)
            case .unavailable:
                return .init(status: .unavailable, reason: .fairnessUnavailable)
            }
        }
        return try check(property)
    }

    private func analyzeLiveness(
        _ property: TemporalCondition<@Sendable (State, State) throws -> Bool>,
        initialStates: [State], reachable: Set<State>, hasFairBehavior: Bool,
        renderScope: (Scope) throws -> String
    ) throws -> TemporalAnalysis<State, Action?> {
        let predicate: @Sendable (State, State) throws -> Bool
        switch property {
        case .eventually(let value), .alwaysEventually(let value), .eventuallyAlways(let value):
            predicate = value
        case .leadsTo(_, let target), .eventuallyIfEver(_, let target): predicate = target
        case .always, .all, .conditional: preconditionFailure("Transition and compound conditions are checked before state liveness conditions")
        }
        let negative = try reachable.filter { try !predicate($0, $0) }
        let search: LassoSearch<State>

        switch TemporalPolicy.lassoShape(property.policyKind) {
        case .negativeThroughout:
            search = .init(cycleStates: negative, prefixContinuationStates: negative)
        case .negativeCycle:
            search = .init(cycleStates: negative)
        case .visitsNegative:
            search = .init(cycleStates: reachable, cycleRequiredStates: negative)
        case .afterTrigger:
            guard case .leadsTo(let trigger, _) = property else { preconditionFailure("Expected a leads-to trigger") }
            let triggers = Set(try reachable.compactMap { state in
                try trigger(state, state) ? state : nil
            }).intersection(negative)
            let cycleStates = try traversal.reachable(from: Array(triggers), in: negative)
            search = .init(cycleStates: cycleStates, prefixStates: triggers,
                prefixContinuationStates: negative)
        case .triggeredThroughout:
            guard case .eventuallyIfEver(let trigger, _) = property else { preconditionFailure("Expected an eventually-if-ever trigger") }
            let unanswered = try traversal.reachable(from: initialStates.filter { negative.contains($0) }, in: negative)
            let triggers = Set(try unanswered.compactMap { state in try trigger(state, state) ? state : nil })
            let cycleStates = try traversal.reachable(from: Array(triggers), in: negative)
            search = .init(cycleStates: cycleStates, prefixStates: triggers, prefixContinuationStates: negative,
                firstLegStates: negative)
        case .none: preconditionFailure("Transition and compound conditions are checked before state liveness conditions")
        }

        let components = try fairComponents(in: search.cycleStates, fairness: fairness, enabled: enabled)
        let witness = try findWitness(
            components.fair,
            initialStates: initialStates,
            prefixStates: search.prefixStates,
            prefixContinuationStates: search.prefixContinuationStates,
            cycleRequiredStates: search.cycleRequiredStates,
            firstLegStates: search.firstLegStates,
            fairness: fairness,
            enabled: enabled
        )
        let verdict: TemporalAnalysis<State, Action?> = TemporalPolicy.witnessResult(
            hasWitness: witness != nil, hasBehavior: hasFairBehavior).analysis()
        return .init(
            status: verdict.status,
            reason: verdict.reason,
            witness: witness,
            enabledActions: try renderedEnabledness(enabled, renderScope: renderScope),
            fairComponents: components.fair,
            rejectedComponents: components.rejected
        )
    }

    private func analyzeSafetyPrefix(
        _ predicate: @Sendable (State, State) throws -> Bool,
        initialStates: [State], reachable: Set<State>
    ) throws -> TemporalAnalysis<State, Action?> {
        var paths = traversal.prefixPaths(in: nil)
        let roots = initialStates.sorted(by: stateOrder)
        var shortest: TemporalSafetyPrefix<State, Action?>?
        for source in reachable.sorted(by: stateOrder) {
            let badState = try !predicate(source, source)
            // State predicates are checked at the source without fabricating a stutter step.
            let badEdge = try badState ? nil : traversal.orderedEdges(from: source).first { edge in
                try !predicate(source, edge.target)
            }
            guard badState || badEdge != nil else { continue }
            for initial in roots {
                guard let path = try paths.path(from: initial, to: source) else { continue }
                let states = badEdge.map { path.0 + [$0.target] } ?? path.0
                guard WitnessSelection.prefers([states.count], over: shortest.map { [$0.states.count] } ?? []) else { continue }
                let actions = path.1.map(\.action)
                shortest = .init(states: states, actions: badEdge.map { actions + [$0.action] } ?? actions)
            }
        }
        if let shortest { return .init(status: .violated, reason: .violatingSafetyPrefix, safetyPrefix: shortest) }
        return .init(status: .satisfied, reason: .satisfied)
    }

    /// Checks a nested always predicate on permitted infinite behaviors.
    private func analyzeAlwaysTransition(
        _ predicate: @Sendable (State, State) throws -> Bool,
        initialStates: [State], reachable: Set<State>,
        components: (fair: [Set<State>], rejected: [Set<State>]),
        renderScope: (Scope) throws -> String
    ) throws -> TemporalAnalysis<State, Action?> {
        var prefixes = traversal.prefixPaths(in: nil)
        let orderedInitialStates = initialStates.sorted(by: stateOrder)
        var witness: FairLassoWitness<State, Action?>?
        var order: WitnessRanks?
        for source in reachable.sorted(by: stateOrder) {
            for edge in edges(from: source).sorted(by: edgeOrder) {
                guard try !predicate(source, edge.target), !components.fair.isEmpty else { continue }
                let ranks = order ?? witnessRanks()
                order = ranks
                guard let suffix = try findWitness(components.fair, initialStates: [edge.target],
                    prefixStates: nil, prefixContinuationStates: nil, cycleRequiredStates: nil,
                    fairness: fairness, enabled: enabled, sharedRanks: ranks) else { continue }
                for initial in orderedInitialStates {
                    guard let prefix = try prefixes.path(from: initial, to: source) else { continue }
                    let candidate = FairLassoWitness(
                        prefix: prefix.0 + [edge.target] + suffix.prefix.dropFirst(),
                        cycle: suffix.cycle,
                        prefixActions: prefix.1.map(\.action) + [edge.action] + suffix.prefixActions,
                        cycleActions: suffix.cycleActions)
                    if ranks.prefers(candidate, over: witness) { witness = candidate }
                }
            }
        }
        let verdict: TemporalAnalysis<State, Action?> = TemporalPolicy.witnessResult(
            hasWitness: witness != nil, hasBehavior: !components.fair.isEmpty).analysis()
        return .init(status: verdict.status, reason: verdict.reason, witness: witness,
            enabledActions: try renderedEnabledness(enabled, renderScope: renderScope),
            fairComponents: components.fair, rejectedComponents: components.rejected)
    }

    package func hasFairBehavior(initialStates: [State]) throws -> Bool {
        switch TemporalPolicy.behavior(rootsExist: !initialStates.isEmpty, fairnessEmpty: fairness.isEmpty) {
        case .absent: return false
        case .stuttering: return true
        case .components:
            let reachable = try traversal.reachable(from: initialStates)
            return try !fairComponents(in: reachable, fairness: fairness, enabled: enabled).fair.isEmpty
        }
    }

    /// Finds a concrete fair behavior that eventually stops taking an abstract fair action.
    package func fairnessViolation(
        initialStates: [State], isStrong: Bool, enabledStates: Set<State>,
        takesAction: @Sendable (State, State) -> Bool
    ) throws -> FairLassoWitness<State, Action?>? {
        guard !enabledStates.isEmpty else { return nil }
        let cycleStates: Set<State>
        let requiredStates: Set<State>?
        switch TemporalPolicy.fairnessShape(isStrong: isStrong) {
        case .visitsNegative:
            cycleStates = states
            requiredStates = enabledStates
        case .negativeCycle:
            cycleStates = enabledStates
            requiredStates = nil
        default: preconditionFailure("Unexpected fairness search shape")
        }
        func allowsEdge(_ edge: GraphEdge<State, Action>) -> Bool {
            !takesAction(edge.source, edge.target)
        }
        let components = try fairComponents(in: cycleStates, fairness: fairness, enabled: enabled,
            allowsEdge: allowsEdge)
        return try findWitness(components.fair, initialStates: initialStates,
            prefixStates: nil, prefixContinuationStates: nil,
            cycleRequiredStates: requiredStates,
            fairness: fairness, enabled: enabled, allowsCycleEdge: allowsEdge)
    }

    private func renderedEnabledness(
        _ enabled: [Scope: [State: Bool]],
        renderScope: (Scope) throws -> String
    ) throws -> [String: [State: Bool]] {
        var rendered: [String: [State: Bool]] = [:]
        for entry in enabled {
            rendered[try renderScope(entry.key)] = entry.value
        }
        return rendered
    }

    private func hasValidActions() -> Bool {
        transitions.values.allSatisfy { $0.allSatisfy { $0.action != nil } }
    }

    /// The explicit edges from `state` that `keep` keeps, in `transitions` order, each with whether it takes each
    /// fairness condition's action.
    private func explicitEdges(
        from state: State, keeping keep: (GraphEdge<State, Action>) -> Bool
    ) -> [(edge: GraphEdge<State, Action>, takes: ArraySlice<Bool>)] {
        let edges = explicitEdges(from: state)
        let conditions = fairness.count
        let row = takes[state] ?? []
        return edges.indices.compactMap { index in
            guard keep(edges[index]) else { return nil }
            let start = index * conditions
            return (edges[index], row.isEmpty ? ArraySlice(repeating: false, count: conditions) : row[start..<start + conditions])
        }
    }

    private func fairComponents(
        in states: Set<State>,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsEdge: (GraphEdge<State, Action>) -> Bool = { _ in true }
    ) throws -> (fair: [Set<State>], rejected: [Set<State>]) {
        var fair: [Set<State>] = []
        var rejected: [Set<State>] = []
        var pending = states
        var frames: [[Set<State>]] = []
        var engine = try ComponentPruning.Machine.makeMachine(configuration: .init(nodeCount: states.count))
        while engine.state.phase != .done {
            switch engine.state.phase {
            case .partition:
                let components = try stronglyConnectedComponents(in: pending, allowsEdge: allowsEdge)
                let depth = engine.state.pending.count
                try engine.step(.partitioned(count: components.count))
                if engine.state.pending.count > depth { frames.append(components) }
            case .advance:
                try engine.step(.advance)
                if frames.count > engine.state.pending.count { frames.removeLast() }
            case .component:
                let depth = engine.state.pending.count - 1
                let component = frames[depth][engine.state.position[depth]]
                let decision: ComponentPruning.Verdict
                switch try verdict(on: component, fairness: fairness, enabled: enabled, allowsEdge: allowsEdge) {
                case .fair:
                    decision = .fair
                    pending = []
                case .unfair:
                    decision = .unfair
                    pending = []
                case .reducible(let remaining):
                    decision = .reducible
                    pending = remaining
                }
                try engine.step(.classify(size: component.count, verdict: decision, remaining: pending.count))
                if engine.state.accepted { fair.append(component) } else { rejected.append(component) }
            case .done: break
            }
        }
        return (fair, rejected)
    }

    /// Whether `component` can hold a fair behavior. When a strong condition rules it out, the states where that
    /// condition's action is not enabled remain to search again.
    ///
    /// The decision is the machine generated from the `FairComponentVerdict` model. This function numbers the
    /// component's states in state order, lists the allowed edges that stay inside it, and says which edge takes and
    /// which state enables each condition's action.
    private func verdict(
        on component: Set<State>,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsEdge: (GraphEdge<State, Action>) -> Bool
    ) throws -> ComponentVerdict<State> {
        let ordered = component.sorted(by: stateOrder)
        var nodes: [State: Int] = [:]
        nodes.reserveCapacity(ordered.count)
        for (position, state) in ordered.enumerated() { nodes[state] = position + 1 }
        let edgeLists = ordered.map { state in
            explicitEdges(from: state) { component.contains($0.target) && allowsEdge($0) }
        }
        let listed = Array(edgeLists.joined())
        let result = try FairComponentVerdict.run(.init(
            nodeCount: ordered.count,
            offsets: edgeLists.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: listed.map { nodes[$0.edge.target] ?? 0 },
            conditionCount: fairness.count,
            strong: fairness.map(\.isStrong),
            takes: Array(listed.map(\.takes).joined()),
            enabled: ordered.flatMap { state in fairness.map { enabled[$0.scope]?[state] == true } }))
        switch result.verdict {
        case .fair: return .fair
        case .reducible: return .reducible(remaining: Set(result.remaining.map { ordered[$0 - 1] }))
        case .unfair: return .unfair
        case .undecided: preconditionFailure("A finished FairComponentVerdict run always decides")
        }
    }

}

extension LivenessChecker {
    private func findWitness(
        _ components: [Set<State>],
        initialStates: [State],
        prefixStates: Set<State>?,
        prefixContinuationStates: Set<State>?,
        cycleRequiredStates: Set<State>?,
        firstLegStates: Set<State>? = nil,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsCycleEdge: (GraphEdge<State, Action>) -> Bool = { _ in true },
        sharedRanks: WitnessRanks? = nil
    ) throws -> FairLassoWitness<State, Action?>? {
        guard LassoCandidateControl.shouldSearch(hasComponents: !components.isEmpty, prefixRequired: prefixStates != nil,
            prefixExists: prefixStates?.isEmpty == false, cycleRequired: cycleRequiredStates != nil,
            cycleExists: cycleRequiredStates?.isEmpty == false) else { return nil }
        let ranks = sharedRanks ?? witnessRanks()
        var bestWitness: FairLassoWitness<State, Action?>?
        func consider(prefix: ([State], [GraphEdge<State, Action>]), cycle: ([State], [GraphEdge<State, Action>])) {
            let candidate = FairLassoWitness(prefix: prefix.0, cycle: cycle.0, prefixActions: prefix.1.map(\.action),
                cycleActions: cycle.1.map(\.action))
            if ranks.prefers(candidate, over: bestWitness) { bestWitness = candidate }
        }
        let orderedInitialStates = initialStates.sorted(by: stateOrder)
        let requiredPrefixStates = prefixStates?.sorted(by: stateOrder) ?? []
        let groups = components.map { component in
            let required = cycleRequiredStates?.intersection(component) ?? []
            let eligible = LassoCandidateControl.componentEligible(cycleRequired: cycleRequiredStates != nil,
                requiredMember: !required.isEmpty)
            let roots = eligible ? component.sorted(by: stateOrder) : []
            return (component: component, required: required, roots: roots)
        }
        var prefixes = traversal.prefixPaths(in: prefixStates == nil ? prefixContinuationStates : firstLegStates)
        var continuations = prefixStates.map { _ in traversal.prefixPaths(in: prefixContinuationStates) }
        var cycle: ([State], [GraphEdge<State, Action>])?
        var first: ([State], [GraphEdge<State, Action>])?
        // With a direct prefix, a candidate through a root has a prefix of at least the root's level in a search from
        // every initial state (the initial states have level one; zero means no prefix reaches the root). Lengths rank
        // first, so a root above the best candidate's prefix length cannot give a preferred candidate.
        let levels: [State: Int]? = prefixStates != nil || !skipsRootsThatCannotWin
            ? nil : try prefixes.levels(from: orderedInitialStates)
        var cycleSearches: [Int: CycleSearchInput] = [:]
        var engine = try LassoCandidateControl.Machine.makeMachine(configuration: .init(
            componentSizes: groups.map { $0.roots.count }, initialCount: orderedInitialStates.count,
            requiresPrefix: prefixStates != nil, requiredPrefixCount: requiredPrefixStates.count))
        while engine.state.phase != .done {
            let state = engine.state
            switch state.phase {
            case .advanceRoot:
                try engine.step(.advanceRoot)
            case .cycle:
                let group = groups[state.component]
                let root = group.roots[state.root]
                if let levels {
                    let level = levels[root] ?? 0
                    if level == 0 || bestWitness.map({ level > $0.prefix.count }) == true {
                        try engine.step(.skipRoot)
                        continue
                    }
                }
                let input = try cycleSearches[state.component] ?? cycleSearchInput(in: group.component,
                    requiredStates: group.required, fairness: fairness, enabled: enabled, allowsEdge: allowsCycleEdge,
                    ranks: ranks)
                // Each component is numbered and listed once, for all of its roots.
                cycleSearches = [state.component: input]
                cycle = try input.cycle(through: root)
                try engine.step(.answerCycle(found: cycle != nil))
            case .directPrefix:
                let prefix = try prefixes.path(from: orderedInitialStates[state.initial], to: groups[state.component].roots[state.root])
                try engine.step(.answerPrefix(found: prefix != nil))
                if engine.state.producedCandidate {
                    guard let prefix, let cycle else { preconditionFailure("Candidate lacks its requested paths") }
                    consider(prefix: prefix, cycle: cycle)
                }
            case .prefixToRequired:
                first = try prefixes.path(from: orderedInitialStates[state.initial], to: requiredPrefixStates[state.required])
                try engine.step(.answerPrefix(found: first != nil))
            case .continuation:
                let second = try continuations?.path(from: requiredPrefixStates[state.required], to: groups[state.component].roots[state.root])
                try engine.step(.answerContinuation(found: second != nil))
                if engine.state.producedCandidate {
                    guard let first, let second, let cycle else { preconditionFailure("Candidate lacks its requested paths") }
                    consider(prefix: (first.0 + second.0.dropFirst(), first.1 + second.1), cycle: cycle)
                }
            case .advancePrefix:
                try engine.step(.advancePrefix)
            case .done: break
            }
        }
        return bestWitness
    }

    /// A component numbered and listed for `FairCycleSearch`, once for all of its roots: its states in state order,
    /// each one's allowed edges inside it with its stutter edge in edge order, the edges' actions ranked in action
    /// order, and which edge takes and which state enables each condition's action.
    private struct CycleSearchInput {
        let ordered: [State]
        let nodes: [State: Int]
        let listed: [GraphEdge<State, Action>]
        let configuration: FairCycleSearch.Configuration

        /// The shortest fair cycle through `root` inside the component, and of those the first in state order, then in
        /// action order: the nodes from `root` back to it and the edges between them.
        func cycle(through root: State) throws -> ([State], [GraphEdge<State, Action>])? {
            let base = configuration
            let state = try FairCycleSearch.run(.init(nodeCount: base.nodeCount, offsets: base.offsets,
                targets: base.targets, ranks: base.ranks, conditionCount: base.conditionCount, strong: base.strong,
                takes: base.takes, enabled: base.enabled, required: base.required, root: nodes[root] ?? 0))
            guard state.found else { return nil }
            return (state.cycle.map { ordered[$0 - 1] }, state.cycleEdges.map { listed[$0 - 1] })
        }
    }

    private func cycleSearchInput(
        in component: Set<State>,
        requiredStates: Set<State>,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsEdge: (GraphEdge<State, Action>) -> Bool,
        ranks: WitnessRanks
    ) throws -> CycleSearchInput {
        let ordered = component.sorted(by: stateOrder)
        var nodes: [State: Int] = [:]
        nodes.reserveCapacity(ordered.count)
        for (position, state) in ordered.enumerated() { nodes[state] = position + 1 }
        let stutter = ArraySlice(repeating: false, count: fairness.count)
        let edgeLists = ordered.map { state in
            let stutterEdge = GraphEdge<State, Action>(source: state, action: nil, target: state)
            let explicit = explicitEdges(from: state) { _ in true } + [(stutterEdge, stutter)]
            return explicit.sorted { edgeOrder($0.edge, $1.edge) }
                .filter { component.contains($0.edge.target) && allowsEdge($0.edge) }
        }
        let listed = Array(edgeLists.joined())
        return CycleSearchInput(ordered: ordered, nodes: nodes, listed: listed.map(\.edge), configuration: .init(
            nodeCount: ordered.count,
            offsets: edgeLists.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: listed.map { nodes[$0.edge.target] ?? 0 },
            ranks: listed.map { ranks.actionRank($0.edge.action) },
            conditionCount: fairness.count,
            strong: fairness.map(\.isStrong),
            takes: Array(listed.map(\.takes).joined()),
            enabled: ordered.flatMap { state in fairness.map { enabled[$0.scope]?[state] == true } },
            required: ordered.map { requiredStates.contains($0) },
            root: 0))
    }

    /// The strongly connected components of the allowed states over the allowed edges, in the order
    /// Tarjan's algorithm finishes them: roots in state order, edges in edge order.
    ///
    /// The search is the machine generated from the `StronglyConnectedComponents` model, which TLC checks.
    /// This function numbers the allowed states in state order, lists the targets of each one's allowed edges in edge
    /// order (the stutter edge to the state itself changes nothing and is left out), and maps the nodes back.
    private func stronglyConnectedComponents(
        in allowed: Set<State>, allowsEdge: (GraphEdge<State, Action>) -> Bool = { _ in true }
    ) throws -> [Set<State>] {
        let ordered = allowed.sorted(by: stateOrder)
        var nodes: [State: NodeID] = [:]
        nodes.reserveCapacity(ordered.count)
        for (position, state) in ordered.enumerated() { nodes[state] = NodeID(position) }
        var builder = NumberedGraph.Builder(nodeCapacity: ordered.count)
        for state in ordered {
            builder.addNode(successors: traversal.orderedEdges(from: state).compactMap { edge in
                allowsEdge(edge) ? nodes[edge.target] : nil
            })
        }
        let components = try builder.graph().stronglyConnectedComponents()
        return (0..<components.count).map { number in
            Set(components.members(of: number).map { ordered[$0.index] })
        }
    }

    private func explicitEdges(from state: State) -> [GraphEdge<State, Action>] {
        transitions[state] ?? []
    }

    private func edges(from state: State) -> [GraphEdge<State, Action>] {
        explicitEdges(from: state) + [.init(source: state, action: nil, target: state)]
    }
}

/// What `FairComponentVerdict` decided about one component, in the checker's states.
private enum ComponentVerdict<State: Hashable & Sendable> {
    case fair
    case unfair
    /// A strong condition rules the component out; these states remain to search again.
    case reducible(remaining: Set<State>)
}

private struct LassoSearch<State: Hashable & Sendable> {
    let cycleStates: Set<State>
    // nil imposes no visit requirement; an empty set makes the requirement impossible.
    let prefixStates: Set<State>?
    let prefixContinuationStates: Set<State>?
    let cycleRequiredStates: Set<State>?
    /// The states the path from a root to a required prefix state may use; nil leaves that path free.
    let firstLegStates: Set<State>?

    init(
        cycleStates: Set<State>,
        prefixStates: Set<State>? = nil,
        prefixContinuationStates: Set<State>? = nil,
        cycleRequiredStates: Set<State>? = nil,
        firstLegStates: Set<State>? = nil
    ) {
        self.cycleStates = cycleStates
        self.firstLegStates = firstLegStates
        self.prefixStates = prefixStates
        self.prefixContinuationStates = prefixContinuationStates
        self.cycleRequiredStates = cycleRequiredStates
    }
}

package struct GraphEdge<State: Hashable & Sendable, Action: Hashable & Sendable>: Hashable, Sendable {
    package let source: State
    package let action: Action?
    package let target: State
}

/// Adapts the checker's explicit edges to the generated search's one-based state numbers.
/// Reachability, witness prefixes and SCCs share the same stable edge sort.
private struct LivenessTraversal<State: Hashable & Sendable, Action: Hashable & Sendable>: Sendable {
    let states: [State]
    let numbers: [State: Int]
    let edges: [GraphEdge<State, Action>]
    let ordered: LivenessAdjacency

    init(states: Set<State>, transitions: [State: [GraphEdge<State, Action>]],
         orderedBy: (GraphEdge<State, Action>, GraphEdge<State, Action>) -> Bool) {
        let allStates = Array(states)
        self.states = allStates
        let numbers = Dictionary(uniqueKeysWithValues: allStates.enumerated().map { ($0.element, $0.offset + 1) })
        self.numbers = numbers
        var offsets = [0]
        offsets.reserveCapacity(states.count + 1)
        var targets: [Int] = []
        var orderedEdges: [GraphEdge<State, Action>] = []
        for state in allStates {
            let row = transitions[state] ?? []
            // Incomplete or invalid public analysis is rejected before these rows are used.
            for edge in row.sorted(by: orderedBy) {
                guard let target = numbers[edge.target] else { continue }
                targets.append(target)
                orderedEdges.append(edge)
            }
            offsets.append(targets.count)
        }
        edges = orderedEdges
        ordered = .init(offsets: offsets, targets: targets, originalPositions: nil)
    }

    func orderedEdges(from state: State) -> ArraySlice<GraphEdge<State, Action>> {
        guard let number = numbers[state] else { return [] }
        return edges[ordered.row(number)]
    }

    func reachable(from initial: [State], in allowed: Set<State>? = nil) throws -> Set<State> {
        guard !initial.isEmpty else { return [] }
        var paths = prefixPaths(in: allowed)
        return try paths.reachable(from: initial)
    }

    func prefixPaths(in allowed: Set<State>?) -> LivenessPrefixPaths<State, Action> {
        let graph = allowed.map { ordered.restrictingTargets(to: numbered($0)) } ?? ordered
        return .init(traversal: self, graph: graph, allowed: allowed)
    }

    private func numbered(_ members: Set<State>) -> Set<Int> {
        Set(members.compactMap { numbers[$0] })
    }
}

private struct LivenessAdjacency: Sendable {
    let offsets: [Int]
    let targets: [Int]
    // A filtered target row preserves each surviving edge's position in the unfiltered row table.
    let originalPositions: [Int]?

    func row(_ number: Int) -> Range<Int> {
        offsets[number - 1]..<offsets[number]
    }

    func restrictingTargets(to allowed: Set<Int>) -> Self {
        var filteredOffsets = [0]
        filteredOffsets.reserveCapacity(offsets.count)
        var filteredTargets: [Int] = []
        var positions: [Int] = []
        for number in 1..<offsets.count {
            for position in row(number) where allowed.contains(targets[position]) {
                filteredTargets.append(targets[position])
                positions.append(position)
            }
            filteredOffsets.append(filteredTargets.count)
        }
        return .init(offsets: filteredOffsets, targets: filteredTargets, originalPositions: positions)
    }

    func search(from initial: [Int]) throws -> ShortestTraceSearch.State {
        let config = ShortestTraceSearch.Configuration(stateCount: offsets.count - 1, offsets: offsets,
            targets: targets, initial: initial, goal: 0)
        var machine = try ShortestTraceSearch.Machine.makeMachine(configuration: config)
        try machine.runToCompletion(maximumSteps: config.stepBound)
        return machine.state
    }
}

private struct LivenessPrefixPaths<State: Hashable & Sendable, Action: Hashable & Sendable> {
    let traversal: LivenessTraversal<State, Action>
    let graph: LivenessAdjacency
    let allowed: Set<State>?
    var trees: [Int: (parent: [Int], parentEdge: [Int])] = [:]

    mutating func reachable(from initial: [State]) throws -> Set<State> {
        let roots = initial.compactMap { traversal.numbers[$0] }
        let searched = try graph.search(from: roots)
        // A single root yields the same ordered predecessor tree as a prefix search from that root.
        if roots.count == 1, let root = roots.first {
            trees[root] = (searched.parent, searched.parentEdge)
        }
        return Set(searched.queue.map { traversal.states[$0 - 1] })
    }

    /// Each state's level in one search from every allowed state of `initial`: one for an initial state, one more
    /// than its parent's for any other, and no entry where no path reaches it. A path from an initial state to a
    /// state has at least as many states as the state's level.
    mutating func levels(from initial: [State]) throws -> [State: Int] {
        let roots = initial.compactMap { state in allowed?.contains(state) == false ? nil : traversal.numbers[state] }
        guard !roots.isEmpty else { return [:] }
        let searched = try graph.search(from: roots)
        var levels: [State: Int] = [:]
        levels.reserveCapacity(searched.queue.count)
        for number in searched.queue { levels[traversal.states[number - 1]] = searched.level[number - 1] }
        return levels
    }

    mutating func path(from source: State, to destination: State) throws -> ([State], [GraphEdge<State, Action>])? {
        guard allowed?.contains(source) != false, allowed?.contains(destination) != false,
              let start = traversal.numbers[source], let end = traversal.numbers[destination] else { return nil }
        if source == destination { return ([source], []) }
        guard graph.targets[graph.row(start)].contains(where: { $0 != start }) else { return nil }

        let tree: (parent: [Int], parentEdge: [Int])
        if let cached = trees[start] {
            tree = cached
        } else {
            let searched = try graph.search(from: [start])
            tree = (searched.parent, searched.parentEdge)
            // Keep storage linear in the graph even when a property has many possible triggers.
            if trees.count < 1 + graph.targets.count / graph.offsets.count { trees[start] = tree }
        }
        guard tree.parentEdge[end - 1] != 0 else { return nil }

        var states = [destination]
        var edges: [GraphEdge<State, Action>] = []
        var current = end
        while current != start {
            let position = tree.parentEdge[current - 1] - 1
            edges.append(traversal.edges[graph.originalPositions?[position] ?? position])
            current = tree.parent[current - 1]
            states.append(traversal.states[current - 1])
        }
        return (states.reversed(), edges.reversed())
    }
}

extension LivenessChecker {
    private static func graphActionOrder(_ lhs: Action?, _ rhs: Action?, by actionOrder: (Action, Action) -> Bool) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return false
        case (nil, .some):
            return false
        case (.some, nil):
            return true
        case (.some(let lhs), .some(let rhs)):
            return actionOrder(lhs, rhs)
        }
    }
}
extension LivenessChecker {
    private func witnessRanks() -> WitnessRanks {
        let actions = transitions.values.reduce(into: Set<Action>()) { actions, row in
            for edge in row {
                if let action = edge.action { actions.insert(action) }
            }
        }
        return .init(states: Self.ranks(states, by: stateOrder), actions: Self.ranks(actions, by: actionOrder))
    }

    /// Number the caller's order. Distinct values may compare equally; they receive the same rank.
    private static func ranks<Value: Hashable>(_ values: Set<Value>, by precedes: (Value, Value) -> Bool) -> [Value: Int] {
        var result: [Value: Int] = [:]
        var previous: Value?
        var rank = 0
        for value in values.sorted(by: precedes) {
            if previous.map({ precedes($0, value) }) ?? true { rank += 1 }
            result[value] = rank
            previous = value
        }
        return result
    }

    private struct WitnessRanks {
        let states: [State: Int]
        let actions: [Action: Int]

        /// The selector decides from the relevant prefix of the order key. Equal lengths let it compare states;
        /// equal concrete state arrays let it compare actions. In particular, different state arrays whose state
        /// ranks compare equally retain the earlier candidate, even when their action ranks differ.
        func prefers(_ candidate: FairLassoWitness<State, Action?>, over incumbent: FairLassoWitness<State, Action?>?) -> Bool {
            let lengths = [candidate.prefix.count, candidate.cycleActions.count]
            let previousLengths = incumbent.map { [$0.prefix.count, $0.cycleActions.count] } ?? []
            // Avoid constructing state/action keys when the lengths already distinguish the witnesses.
            let sameLengths = lengths == previousLengths
            let nodes = sameLengths ? candidate.prefix + candidate.cycle : []
            let previousNodes = sameLengths ? (incumbent.map { $0.prefix + $0.cycle } ?? []) : []
            switch WitnessSelection.ranking(hasIncumbent: incumbent != nil, lengthsEqual: sameLengths,
                statesEqual: nodes == previousNodes) {
            case .lengths: return WitnessSelection.prefers(lengths, over: previousLengths)
            case .states:
                return WitnessSelection.prefers(lengths + nodes.map(stateRank),
                    over: previousLengths + previousNodes.map(stateRank))
            case .actions:
                guard let incumbent else { preconditionFailure("An action comparison needs an incumbent") }
                return WitnessSelection.prefers(lengths + (candidate.prefixActions + candidate.cycleActions).map(actionRank),
                    over: previousLengths + (incumbent.prefixActions + incumbent.cycleActions).map(actionRank))
            }
        }

        func stateRank(_ state: State) -> Int {
            guard let rank = states[state] else { preconditionFailure("Witness state is outside its graph") }
            return rank
        }

        /// The implicit stutter edge has no action and ranks after every explicit action.
        func actionRank(_ action: Action?) -> Int {
            guard let action else { return actions.count + 1 }
            guard let rank = actions[action] else { preconditionFailure("Witness action is outside its graph") }
            return rank
        }
    }
}

private extension TemporalCondition {
    var policyKind: TemporalPolicy.Kind {
        switch self {
        case .always: .always
        case .eventually: .eventually
        case .alwaysEventually: .alwaysEventually
        case .eventuallyAlways: .eventuallyAlways
        case .leadsTo: .leadsTo
        case .eventuallyIfEver: .eventuallyIfEver
        case .all: .conjunction
        case .conditional: .conditional
        }
    }
}

private extension TemporalAnalysisStatus {
    var policyStatus: TemporalPolicy.Status {
        switch self {
        case .satisfied: .satisfied
        case .violated: .violated
        case .unavailable: .unavailable
        case .vacuous: .vacuous
        }
    }
}

private extension TemporalPolicy.Status {
    func analysis<State: Hashable & Sendable, Action: Equatable & Sendable>() -> TemporalAnalysis<State, Action> {
        switch self {
        case .satisfied: .init(status: .satisfied, reason: .satisfied)
        case .violated: .init(status: .violated, reason: .violatingFairLasso)
        case .unavailable: .init(status: .unavailable, reason: .fairnessUnavailable)
        case .vacuous: .init(status: .vacuous, reason: .noFairBehavior)
        case .none: preconditionFailure("An absent observation has no verdict")
        }
    }
}
