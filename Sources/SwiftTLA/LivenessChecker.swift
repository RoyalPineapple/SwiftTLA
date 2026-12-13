import Foundation

public enum TemporalAnalysisStatus: Equatable, Sendable {
    case satisfied
    case violated
    case unavailable
}

public enum TemporalDiagnosticReason: String, Equatable, Sendable {
    case satisfied
    case violatingFairLasso = "violating-fair-lasso"
    case missingInitialStateIdentity = "missing-initial-state-identity"
    case invalidGraphTopology = "invalid-graph-topology"
    case incompleteExploration = "incomplete-exploration"
    case viewOmittedSnapshots = "view-omitted-snapshots"
    case traversalContext = "traversal-context"
    case unknownAction = "unknown-action"
}

public struct FairLassoWitness<State: Hashable & Sendable, Action: Equatable & Sendable>: Equatable, Sendable {
    public let prefix: [State]
    public let cycle: [State]
    public let prefixActions: [Action]
    public let cycleActions: [Action]

    init(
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

public struct TemporalAnalysis<State: Hashable & Sendable, Action: Equatable & Sendable>: Equatable, Sendable {
    public let status: TemporalAnalysisStatus
    public let reason: TemporalDiagnosticReason
    public let witness: FairLassoWitness<State, Action>?
    public let enabledActions: [String: [State: Bool]]
    public let fairComponents: [Set<State>]
    public let rejectedComponents: [Set<State>]

    public init(
        status: TemporalAnalysisStatus,
        reason: TemporalDiagnosticReason,
        witness: FairLassoWitness<State, Action>? = nil,
        enabledActions: [String: [State: Bool]] = [:],
        fairComponents: [Set<State>] = [],
        rejectedComponents: [Set<State>] = []
    ) {
        self.status = status
        self.reason = reason
        self.witness = witness
        self.enabledActions = enabledActions
        self.fairComponents = fairComponents
        self.rejectedComponents = rejectedComponents
    }

    func map<NewState: Hashable & Sendable, NewAction: Equatable & Sendable>(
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
            enabledActions: enabledActions.mapValues(values),
            fairComponents: fairComponents.map { try Set($0.map(state)) },
            rejectedComponents: rejectedComponents.map { try Set($0.map(state)) }
        )
    }

}

/// Bounded liveness checking over `[][Next]_vars` behaviors.
///
/// Every reachable state has an implicit stutter edge. Fairness uses only
/// explicit named-action transitions that change the fairness projection.
package struct LivenessChecker<State: Hashable & Sendable, Action: Hashable & Sendable, Scope: Hashable & Sendable>: Sendable {
    let states: Set<State>
    let transitions: [State: [GraphEdge<State, Action>]]
    let matches: @Sendable (Action, Scope) -> Bool
    let changes: @Sendable (State, State, Scope) -> Bool
    let actionOrder: @Sendable (Action, Action) -> Bool
    let stateOrder: @Sendable (State, State) -> Bool
    private let edgeOrder: @Sendable (GraphEdge<State, Action>, GraphEdge<State, Action>) -> Bool
    private let traversal: LivenessTraversal<State, Action>
    private let fairness: [(scope: Scope, isStrong: Bool)]
    private let enabled: [Scope: [State: Bool]]

    init(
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
        guard isComplete else {
            return .incompleteExploration
        }
        guard !initialStates.isEmpty, initialStates.allSatisfy({ states.contains($0) }) else {
            return .missingInitialStateIdentity
        }

        guard transitions.allSatisfy({ source, transitions in
            states.contains(source) && transitions.allSatisfy { states.contains($0.target) }
        }) else {
            return .invalidGraphTopology
        }

        guard hasValidActions() else {
            return .unknownAction
        }
        return nil
    }

    func analyze(
        _ property: TemporalCondition<@Sendable (State, State) throws -> Bool>,
        initialStates: [State],
        isComplete: Bool = true,
        renderScope: (Scope) throws -> String
    ) throws -> TemporalAnalysis<State, Action?> {
        if case .always(let predicate) = property {
            return try analyzeAlwaysTransition(predicate, initialStates: initialStates,
                isComplete: isComplete, renderScope: renderScope)
        }
        if let reason = invalidGraph(initialStates: initialStates, isComplete: isComplete) {
            return .init(status: .unavailable, reason: reason)
        }

        if case .conditional(let predicate, let yes, let no) = property {
            var yesStates: [State] = []
            var noStates: [State] = []
            for state in initialStates {
                if try predicate(state, state) { yesStates.append(state) }
                else { noStates.append(state) }
            }
            for (condition, initial) in [(yes, yesStates), (no, noStates)] where !initial.isEmpty {
                let reachable = try traversal.reachable(from: initial)
                let branch = Self(states: reachable,
                    transitions: transitions.filter { reachable.contains($0.key) },
                    fairness: fairness, matches: matches, changes: changes,
                    actionOrder: actionOrder, stateOrder: stateOrder,
                    enabledness: enabled.mapValues { $0.filter { reachable.contains($0.key) } })
                let result = try branch.analyze(condition, initialStates: initial,
                    isComplete: isComplete, renderScope: renderScope)
                if result.status != .satisfied { return result }
            }
            return try analyze(.always { _, _ in true }, initialStates: initialStates,
                isComplete: isComplete, renderScope: renderScope)
        }

        if case .all(let conditions) = property {
            for condition in conditions {
                let result = try analyze(condition, initialStates: initialStates,
                    isComplete: isComplete, renderScope: renderScope)
                if result.status != .satisfied { return result }
            }
            return try analyze(.always { _, _ in true }, initialStates: initialStates,
                isComplete: isComplete, renderScope: renderScope)
        }

        let predicate: @Sendable (State, State) throws -> Bool
        switch property {
        case .eventually(let value), .alwaysEventually(let value), .eventuallyAlways(let value):
            predicate = value
        case .leadsTo(_, let target): predicate = target
        case .always, .all, .conditional: preconditionFailure("Transition and compound conditions are checked before state liveness conditions")
        }
        let negative = try states.filter { try !predicate($0, $0) }
        let allStates = states
        let search: LassoSearch<State>

        switch property {
        case .eventually:
            search = .init(cycleStates: negative, prefixContinuationStates: negative)
        case .alwaysEventually:
            search = .init(cycleStates: negative)
        case .eventuallyAlways:
            search = .init(cycleStates: allStates, cycleRequiredStates: negative)
        case .leadsTo(let trigger, _):
            let triggers = Set(try states.compactMap { state in
                try trigger(state, state) ? state : nil
            }).intersection(negative)
            let cycleStates = try traversal.reachable(from: Array(triggers), in: negative)
            search = .init(cycleStates: cycleStates, prefixStates: triggers,
                prefixContinuationStates: negative)
        case .always, .all, .conditional: preconditionFailure("Transition and compound conditions are checked before state liveness conditions")
        }

        let components = try fairComponents(in: search.cycleStates, fairness: fairness, enabled: enabled)
        let witness = try findWitness(
            components.fair,
            initialStates: initialStates,
            prefixStates: search.prefixStates,
            prefixContinuationStates: search.prefixContinuationStates,
            cycleRequiredStates: search.cycleRequiredStates,
            fairness: fairness,
            enabled: enabled
        )
        return .init(
            status: witness == nil ? .satisfied : .violated,
            reason: witness == nil ? .satisfied : .violatingFairLasso,
            witness: witness,
            enabledActions: try renderedEnabledness(enabled, renderScope: renderScope),
            fairComponents: components.fair,
            rejectedComponents: components.rejected
        )
    }

    /// Checks an action predicate on every step of each permitted infinite behavior.
    private func analyzeAlwaysTransition(
        _ predicate: @Sendable (State, State) throws -> Bool,
        initialStates: [State],
        isComplete: Bool = true,
        renderScope: (Scope) throws -> String
    ) throws -> TemporalAnalysis<State, Action?> {
        if let reason = invalidGraph(initialStates: initialStates, isComplete: isComplete) {
            return .init(status: .unavailable, reason: reason)
        }
        let components = try fairComponents(in: states, fairness: fairness, enabled: enabled)

        var prefixes = traversal.prefixPaths(in: nil)
        let reachable = try prefixes.reachable(from: initialStates)
        let orderedInitialStates = initialStates.sorted(by: stateOrder)
        var witness: FairLassoWitness<State, Action?>?
        for source in reachable.sorted(by: stateOrder) {
            for edge in edges(from: source).sorted(by: edgeOrder) {
                guard try !predicate(source, edge.target),
                      let suffix = try findWitness(components.fair, initialStates: [edge.target],
                        prefixStates: nil, prefixContinuationStates: nil, cycleRequiredStates: nil,
                        fairness: fairness, enabled: enabled) else { continue }
                for initial in orderedInitialStates {
                    guard let prefix = try prefixes.path(from: initial, to: source) else { continue }
                    let candidate = FairLassoWitness(
                        prefix: prefix.0 + [edge.target] + suffix.prefix.dropFirst(),
                        cycle: suffix.cycle,
                        prefixActions: prefix.1.map(\.action) + [edge.action] + suffix.prefixActions,
                        cycleActions: suffix.cycleActions)
                    if let witness, !witnessOrder(candidate, witness) { continue }
                    witness = candidate
                }
            }
        }
        return .init(status: witness == nil ? .satisfied : .violated,
            reason: witness == nil ? .satisfied : .violatingFairLasso, witness: witness,
            enabledActions: try renderedEnabledness(enabled, renderScope: renderScope),
            fairComponents: components.fair, rejectedComponents: components.rejected)
    }

    /// Finds a concrete fair behavior that eventually stops taking an abstract fair action.
    func fairnessViolation(
        initialStates: [State], isStrong: Bool, enabledStates: Set<State>,
        takesAction: @Sendable (State, State) -> Bool
    ) throws -> FairLassoWitness<State, Action?>? {
        guard !enabledStates.isEmpty else { return nil }
        let cycleStates = isStrong ? states : enabledStates
        func allowsEdge(_ edge: GraphEdge<State, Action>) -> Bool {
            !takesAction(edge.source, edge.target)
        }
        let components = try fairComponents(in: cycleStates, fairness: fairness, enabled: enabled,
            allowsEdge: allowsEdge)
        return try findWitness(components.fair, initialStates: initialStates,
            prefixStates: nil, prefixContinuationStates: nil,
            cycleRequiredStates: isStrong ? enabledStates : nil,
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

    private func matches(_ edge: GraphEdge<State, Action>, _ scope: Scope) -> Bool {
        guard let action = edge.action else { return false }
        return matches(action, scope) && changes(edge.source, edge.target, scope)
    }

    private func fairComponents(
        in states: Set<State>,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsEdge: (GraphEdge<State, Action>) -> Bool = { _ in true }
    ) throws -> (fair: [Set<State>], rejected: [Set<State>]) {
        var fair: [Set<State>] = []
        var rejected: [Set<State>] = []

        func prune(_ candidates: Set<State>) throws {
            for component in try stronglyConnectedComponents(in: candidates, allowsEdge: allowsEdge) where !component.isEmpty {
                if let action = fairness.compactMap({ condition -> Scope? in
                    guard condition.isStrong else { return nil }
                    return isFair(condition, in: component, enabled: enabled, allowsEdge: allowsEdge) ? nil : condition.scope
                }).first {
                    rejected.append(component)
                    let reduced = component.filter { enabled[action]?[$0] != true }
                    if !reduced.isEmpty { try prune(Set(reduced)) }
                    continue
                }
                if fairness.contains(where: { !isFair($0, in: component, enabled: enabled, allowsEdge: allowsEdge) }) {
                    rejected.append(component)
                } else {
                    fair.append(component)
                }
            }
        }

        try prune(states)
        return (fair, rejected)
    }

    private func isFair(
        _ condition: (scope: Scope, isStrong: Bool),
        in component: Set<State>,
        enabled: [Scope: [State: Bool]],
        allowsEdge: (GraphEdge<State, Action>) -> Bool
    ) -> Bool {
        let taken = component.contains { state in
            explicitEdges(from: state).contains { edge in
                allowsEdge(edge) && matches(edge, condition.scope) && component.contains(edge.target)
            }
        }
        if taken { return true }
        let enabledStates = component.filter { enabled[condition.scope]?[$0] == true }
        return condition.isStrong ? enabledStates.isEmpty : enabledStates.count < component.count
    }

}

extension LivenessChecker {
    private func findWitness(
        _ components: [Set<State>],
        initialStates: [State],
        prefixStates: Set<State>?,
        prefixContinuationStates: Set<State>?,
        cycleRequiredStates: Set<State>?,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsCycleEdge: (GraphEdge<State, Action>) -> Bool = { _ in true }
    ) throws -> FairLassoWitness<State, Action?>? {
        // A required prefix or cycle state must exist before a witness can exist.
        guard !components.isEmpty, prefixStates?.isEmpty != true, cycleRequiredStates?.isEmpty != true else { return nil }
        var bestWitness: FairLassoWitness<State, Action?>?
        func consider(_ candidate: FairLassoWitness<State, Action?>) {
            if let bestWitness, !witnessOrder(candidate, bestWitness) { return }
            bestWitness = candidate
        }
        let orderedInitialStates = initialStates.sorted(by: stateOrder)
        let requiredPrefixStates = prefixStates.map { $0.sorted(by: stateOrder) }
        var prefixes = traversal.prefixPaths(in: prefixStates == nil ? prefixContinuationStates : nil)
        var continuations = prefixStates.map { _ in traversal.prefixPaths(in: prefixContinuationStates) }
        for component in components {
            let requiredCycle = cycleRequiredStates?.intersection(component) ?? []
            if cycleRequiredStates != nil, requiredCycle.isEmpty { continue }
            for cycleStart in component.sorted(by: stateOrder) {
                guard let cycle = makeCycle(
                    in: component,
                    root: cycleStart,
                    requiredStates: requiredCycle,
                    fairness: fairness,
                    enabled: enabled,
                    allowsEdge: allowsCycleEdge
                ) else { continue }
                for initial in orderedInitialStates {
                    if requiredPrefixStates == nil {
                        if let prefix = try prefixes.path(from: initial, to: cycleStart) {
                            consider(.init(
                                prefix: prefix.0,
                                cycle: cycle.0,
                                prefixActions: prefix.1.map(\.action),
                                cycleActions: cycle.1.map(\.action)
                            ))
                        }
                    } else if let requiredPrefixStates {
                        for required in requiredPrefixStates {
                            guard let first = try prefixes.path(from: initial, to: required),
                                  let second = try continuations?.path(from: required, to: cycleStart) else { continue }
                            consider(.init(
                                prefix: first.0 + second.0.dropFirst(),
                                cycle: cycle.0,
                                prefixActions: (first.1 + second.1).map(\.action),
                                cycleActions: cycle.1.map(\.action)
                            ))
                        }
                    }
                }
            }
        }
        return bestWitness
    }

    private func makeCycle(
        in component: Set<State>,
        root: State,
        requiredStates: Set<State>,
        fairness: [(scope: Scope, isStrong: Bool)],
        enabled: [Scope: [State: Bool]],
        allowsEdge: (GraphEdge<State, Action>) -> Bool
    ) -> ([State], [GraphEdge<State, Action>])? {
        let scopes = Set(fairness.map(\.scope))
        func advance(
            _ configuration: CycleSearchConfiguration<State, Scope>,
            state: State,
            edge: GraphEdge<State, Action>?
        ) -> CycleSearchConfiguration<State, Scope> {
            let taken = edge.flatMap { edge -> Set<Scope>? in
                return Set(scopes.filter { matches(edge, $0) })
            } ?? []
            let disabled = Set(scopes.filter { (enabled[$0]?[state] == true) == false })
            let present = Set(scopes.filter { enabled[$0]?[state] == true })
            return CycleSearchConfiguration<State, Scope>(
                state: state,
                visitedRequiredState: configuration.visitedRequiredState || requiredStates.contains(state),
                takenActions: configuration.takenActions.union(taken),
                disabledActions: configuration.disabledActions.union(disabled),
                enabledActions: configuration.enabledActions.union(present)
            )
        }
        func isFair(_ configuration: CycleSearchConfiguration<State, Scope>) -> Bool {
            guard requiredStates.isEmpty || configuration.visitedRequiredState else { return false }
            return fairness.allSatisfy { condition in
                return condition.isStrong
                    ? configuration.takenActions.contains(condition.scope) || configuration.enabledActions.contains(condition.scope) == false
                    : configuration.takenActions.contains(condition.scope) || configuration.disabledActions.contains(condition.scope)
            }
        }

        let initial = advance(.initial(at: root), state: root, edge: nil)
        var frontier: [CycleSearchConfiguration<State, Scope>: CycleSearchPath<State, Action>] = [
            initial: .init(states: [root], actions: [])
        ]
        var seen: [CycleSearchConfiguration<State, Scope>: CycleSearchPath<State, Action>] = frontier

        while !frontier.isEmpty {
            var next: [CycleSearchConfiguration<State, Scope>: CycleSearchPath<State, Action>] = [:]
            var completed: [CycleSearchPath<State, Action>] = []
            for (configuration, path) in frontier {
                for edge in edges(from: configuration.state).sorted(by: edgeOrder) where component.contains(edge.target) && allowsEdge(edge) {
                    let nextConfiguration = advance(configuration, state: edge.target, edge: edge)
                    let nextPath = CycleSearchPath<State, Action>(
                        states: path.states + [edge.target],
                        actions: path.actions + [edge]
                    )
                    if nextConfiguration.state == root, isFair(nextConfiguration) {
                        completed.append(nextPath)
                        continue
                    }
                    guard let previous = seen[nextConfiguration] else {
                        seen[nextConfiguration] = nextPath
                        if let pending = next[nextConfiguration], cyclePathOrder(nextPath, pending) {
                            next[nextConfiguration] = nextPath
                        } else if next[nextConfiguration] == nil {
                            next[nextConfiguration] = nextPath
                        }
                        continue
                    }
                    if nextPath.actions.count == previous.actions.count, cyclePathOrder(nextPath, previous) {
                        seen[nextConfiguration] = nextPath
                        next[nextConfiguration] = nextPath
                    }
                }
            }
            if let shortest = completed.min(by: cyclePathOrder) {
                return (shortest.states, shortest.actions)
            }
            frontier = next
        }
        return nil
    }

    /// The strongly connected components of the allowed states over the allowed edges, in the order
    /// Tarjan's algorithm finishes them: roots in state order, edges in edge order.
    ///
    /// The search is the machine generated from the `StronglyConnectedComponents` model, which TLC checks.
    /// This function numbers the allowed states from one in state order, lists the targets of each one's
    /// allowed edges in edge order (the stutter edge to the state itself changes nothing and is left out),
    /// and maps the component numbers back.
    private func stronglyConnectedComponents(
        in allowed: Set<State>, allowsEdge: (GraphEdge<State, Action>) -> Bool = { _ in true }
    ) throws -> [Set<State>] {
        let ordered = allowed.sorted(by: stateOrder)
        var numbers: [State: Int] = [:]
        numbers.reserveCapacity(ordered.count)
        for (position, state) in ordered.enumerated() { numbers[state] = position + 1 }
        var offsets = [0]
        offsets.reserveCapacity(ordered.count + 1)
        var targets: [Int] = []
        for state in ordered {
            for edge in traversal.orderedEdges(from: state) where allowsEdge(edge) {
                if let number = numbers[edge.target] { targets.append(number) }
            }
            offsets.append(targets.count)
        }
        let configuration = StronglyConnectedComponents.Configuration(count: ordered.count, offsets: offsets, targets: targets)
        var machine = try StronglyConnectedComponents.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        var components = [Set<State>](repeating: [], count: machine.state.components)
        for (position, state) in ordered.enumerated() { components[machine.state.component[position] - 1].insert(state) }
        return components
    }

    private func explicitEdges(from state: State) -> [GraphEdge<State, Action>] {
        transitions[state] ?? []
    }

    private func edges(from state: State) -> [GraphEdge<State, Action>] {
        explicitEdges(from: state) + [.init(source: state, action: nil, target: state)]
    }
}

private struct LassoSearch<State: Hashable & Sendable> {
    let cycleStates: Set<State>
    // nil imposes no visit requirement; an empty set makes the requirement impossible.
    let prefixStates: Set<State>?
    let prefixContinuationStates: Set<State>?
    let cycleRequiredStates: Set<State>?

    init(
        cycleStates: Set<State>,
        prefixStates: Set<State>? = nil,
        prefixContinuationStates: Set<State>? = nil,
        cycleRequiredStates: Set<State>? = nil
    ) {
        self.cycleStates = cycleStates
        self.prefixStates = prefixStates
        self.prefixContinuationStates = prefixContinuationStates
        self.cycleRequiredStates = cycleRequiredStates
    }
}

package struct GraphEdge<State: Hashable & Sendable, Action: Hashable & Sendable>: Hashable, Sendable {
    let source: State
    let action: Action?
    let target: State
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

private struct CycleSearchConfiguration<State: Hashable & Sendable, Scope: Hashable & Sendable>: Hashable {
    let state: State
    let visitedRequiredState: Bool
    let takenActions: Set<Scope>
    let disabledActions: Set<Scope>
    let enabledActions: Set<Scope>

    static func initial(at state: State) -> CycleSearchConfiguration {
        .init(
            state: state,
            visitedRequiredState: false,
            takenActions: [],
            disabledActions: [],
            enabledActions: []
        )
    }
}

private struct CycleSearchPath<State: Hashable & Sendable, Action: Hashable & Sendable>: Hashable {
    let states: [State]
    let actions: [GraphEdge<State, Action>]
}

extension LivenessChecker {
    private func graphActionOrder(_ lhs: Action?, _ rhs: Action?) -> Bool {
        Self.graphActionOrder(lhs, rhs, by: actionOrder)
    }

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
    private func cyclePathOrder(_ lhs: CycleSearchPath<State, Action>, _ rhs: CycleSearchPath<State, Action>) -> Bool {
        let leftStates = lhs.states
        let rightStates = rhs.states
        if leftStates != rightStates { return leftStates.lexicographicallyPrecedes(rightStates, by: stateOrder) }
        for (left, right) in zip(lhs.actions, rhs.actions) {
            if graphActionOrder(left.action, right.action) { return true }
            if graphActionOrder(right.action, left.action) { return false }
        }
        return false
    }
}
extension LivenessChecker {
    private func witnessOrder(_ lhs: FairLassoWitness<State, Action?>, _ rhs: FairLassoWitness<State, Action?>) -> Bool {
        if lhs.prefix.count != rhs.prefix.count { return lhs.prefix.count < rhs.prefix.count }
        if lhs.cycleActions.count != rhs.cycleActions.count { return lhs.cycleActions.count < rhs.cycleActions.count }
        let left = lhs.prefix + lhs.cycle
        let right = rhs.prefix + rhs.cycle
        if left != right { return left.lexicographicallyPrecedes(right, by: stateOrder) }
        let leftActions = lhs.prefixActions + lhs.cycleActions
        let rightActions = rhs.prefixActions + rhs.cycleActions
        return leftActions.lexicographicallyPrecedes(rightActions, by: graphActionOrder)
    }
}
