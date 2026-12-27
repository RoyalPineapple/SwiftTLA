/// Converts the author's graph and predicates into the numbered inputs of the owned temporal searches.
/// State and edge numbers are one-based. Zero is reserved for an implicit stutter.
package struct TemporalGraphAdapter<State: Hashable & Sendable, Action: Hashable & Sendable, Scope: Hashable & Sendable>: Sendable {
    private let topologyValid: Bool
    private let actionsValid: Bool
    private let stateOrder: @Sendable (State, State) -> Bool
    private let ordered: [State]
    private let numbers: [State: Int]
    private let offsets: [Int]
    private let edges: [GraphEdge<State, Action>]
    private let targets: [Int]
    private let stateRanks: [Int]
    private let actionRanks: [Int]
    private let promises: Fairness
    private let enabled: [Scope: [State: Bool]]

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
        self.stateOrder = stateOrder

        // Equal ordering ranks never merge distinct identities. Row sorting is stable on exact ties.
        let ordered = states.sorted(by: stateOrder)
        let numbers = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset + 1) })
        stateRanks = Self.ranks(ordered, by: stateOrder)
        let actions = Set(transitions.values.joined().compactMap(\.action)).sorted(by: actionOrder)
        let actionRanks = Dictionary(uniqueKeysWithValues: zip(actions, Self.ranks(actions, by: actionOrder)))
        let stutter = actions.count + 1
        var valid = transitions.keys.allSatisfy { numbers[$0] != nil }
        var known = true
        var offsets = [0]
        var targets: [Int] = []
        var edges: [GraphEdge<State, Action>] = []
        for source in ordered {
            let row = (transitions[source] ?? []).sorted { left, right in
                let lhs = left.action.flatMap { actionRanks[$0] } ?? stutter
                let rhs = right.action.flatMap { actionRanks[$0] } ?? stutter
                return lhs == rhs ? stateOrder(left.target, right.target) : lhs < rhs
            }
            for edge in row {
                guard edge.source == source, let target = numbers[edge.target] else {
                    valid = false
                    continue
                }
                if edge.action == nil { known = false }
                edges.append(edge)
                targets.append(target)
            }
            offsets.append(edges.count)
        }
        self.ordered = ordered
        self.numbers = numbers
        self.offsets = offsets
        self.edges = edges
        self.targets = targets
        topologyValid = valid
        actionsValid = known
        self.actionRanks = [stutter] + edges.map { edge in edge.action.flatMap { actionRanks[$0] } ?? stutter }

        // A retained edge supplies its promise bits once. A caller that saw more
        // raw moves than it retained supplies its own enabledness at that boundary.
        var takes: [Bool] = []
        var derived: [Scope: [State: Bool]] = [:]
        if !fairness.isEmpty {
            takes.reserveCapacity(edges.count * fairness.count)
            for (slot, source) in ordered.enumerated() {
                if enabledness == nil {
                    for condition in fairness { derived[condition.scope, default: [:]][source] = false }
                }
                for edge in edges[offsets[slot]..<offsets[slot + 1]] {
                    for condition in fairness {
                        let taking = edge.action.map {
                            matches($0, condition.scope) && changes(source, edge.target, condition.scope)
                        } ?? false
                        takes.append(taking)
                        if taking && enabledness == nil { derived[condition.scope, default: [:]][source] = true }
                    }
                }
            }
        }
        enabled = enabledness ?? derived
        let table = enabled
        promises = Fairness(strong: fairness.map(\.isStrong), takes: takes,
            enabled: ordered.flatMap { state in fairness.map { table[$0.scope]?[state] == true } })
    }

    /// Number the caller's order. Distinct values may compare equally; they receive the same rank.
    private static func ranks<Value>(_ ordered: [Value], by precedes: (Value, Value) -> Bool) -> [Int] {
        var rank = 0
        return ordered.indices.map { index in
            if index == 0 || precedes(ordered[index - 1], ordered[index]) { rank += 1 }
            return rank
        }
    }

    private func invalidGraph(initialStates: [State], isComplete: Bool) -> TemporalDiagnosticReason? {
        let initialsValid = isComplete && !initialStates.isEmpty && initialStates.allSatisfy { numbers[$0] != nil }
        return switch TemporalOrder.graphFailure(complete: isComplete, initials: initialsValid,
                                                 topology: topologyValid, actions: actionsValid) {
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
        let questions = Self.preorder(property)
        // Scope names belong to the graph. Resolve them once, when an evaluated
        // fair predicate first needs them, including in an unselected verdict.
        var names: [String: [State: Bool]]?
        func scopeNames() throws -> [String: [State: Bool]] {
            if let names { return names }
            let table = try renderedEnabledness(enabled, renderScope: renderScope)
            names = table
            return table
        }
        let result = try judge(initialStates, formula: questions.map(\.clause),
                               safetyPrefixes: checkSafetyPrefixes,
                               fairnessAvailable: fairnessAvailable) { index, region, safety, trigger in
            let node = try observe(questions[index - 1], on: region, safety: safety, triggerOnly: trigger)
            if node.kind != .conditional && !(safety && node.kind == .always) { _ = try scopeNames() }
            return node
        }
        return analysis(result, enabledActions: result.reportsFairness ? try scopeNames() : [:])
    }

    package func hasFairBehavior(initialStates: [State]) throws -> Bool {
        let result = try judge(initialStates, formula: [.init(kind: .fairBehavior, children: 0)]) { _, _, _, _ in
            .init(kind: .fairBehavior, children: 0, states: [], moves: [], trigger: [])
        }
        return result.status == .satisfied
    }

    /// Finds a concrete fair behavior that eventually stops taking an abstract fair action.
    package func fairnessViolation(
        initialStates: [State], isStrong: Bool, enabledStates: Set<State>,
        takesAction: @Sendable (State, State) -> Bool
    ) throws -> FairLassoWitness<State, Action?>? {
        let kind: TemporalKind = isStrong ? .strongPromise : .weakPromise
        let result = try judge(initialStates, formula: [.init(kind: kind, children: 0)]) { _, _, _, _ in
            .init(kind: kind, children: 0,
                  states: ordered.map { enabledStates.contains($0) },
                  moves: edges.map { takesAction($0.source, $0.target) },
                  trigger: ordered.map { takesAction($0, $0) })
        }
        return witness(result.trace)
    }

    /// The judge owns the traversal. Supply only the observations requested at its current formula node.
    private func judge(_ roots: [State], formula: [TemporalClause], safetyPrefixes: Bool = false,
                       fairnessAvailable: Bool = true,
                       read: (Int, StateSet, Bool, Bool) throws -> TemporalNode) throws -> TemporalResult {
        let graph = StateGraph(count: ordered.count, offsets: offsets, targets: targets,
                               initial: roots.sorted(by: stateOrder).compactMap { numbers[$0] })
        let input = TemporalGraph(graph: graph, fairness: promises, stateRanks: stateRanks, actionRanks: actionRanks)
        var run = _ModelRun(model: TemporalJudge())
        // The entire run is private until it answers. A failed input discards it.
        try _checkingAssertions(_AuthoredAssertions(sites: [])) {
            run.model.judge(input: input, formula: formula, safetyPrefixes: safetyPrefixes, fairnessAvailable: fairnessAvailable)
        }
        var committed = 0
        while true {
            var question: TemporalJudge.Output?
            let accepted = try ChoicePicker.$current.withValue(nil) {
                try run.drive(input: nil, guarded: false, committed: &committed, take: _checkingMove,
                               publish: { model in
                    guard !model._said.isEmpty else { return }
                    guard model._said.count == 1, question == nil else {
                        throw ComposedRefusal(action: "multiple temporal questions")
                    }
                    question = model._said.first
                    model._said.removeAll(keepingCapacity: true)
                }, settle: { _, _ in })
            }
            guard accepted, let question else { throw ComposedRefusal(action: "missing temporal answer") }
            // The authored predicate belongs to the subject. Only the engine's reply uses its own assertion log.
            let node: TemporalNode
            switch question {
            case .evaluate(let index, let region, let safety):
                node = try read(index, region, safety, false)
            case .trigger(let index, let region):
                node = try read(index, region, false, true)
            case .answer(let result):
                return result
            }
            try _checkingAssertions(_AuthoredAssertions(sites: [])) { try run.model.evaluated(node) }
        }
    }

    private typealias Predicate = @Sendable (State, State) throws -> Bool

    private static func preorder(_ property: TemporalCondition<Predicate>) -> [TemporalCondition<Predicate>] {
        var pending = [property]
        var nodes: [TemporalCondition<Predicate>] = []
        while let next = pending.popLast() {
            nodes.append(next)
            switch next {
            case .all(let children): pending.append(contentsOf: children.reversed())
            case .conditional(_, let yes, let no): pending.append(contentsOf: [no, yes])
            default: break
            }
        }
        return nodes
    }

    private func observe(_ property: TemporalCondition<Predicate>, on region: StateSet,
                         safety: Bool, triggerOnly: Bool) throws -> TemporalNode {
        let clause = property.clause
        func bits(_ predicate: Predicate) throws -> [Bool] {
            try ordered.indices.map { slot in
                guard region.members[slot] else { return false }
                return try predicate(ordered[slot], ordered[slot])
            }
        }
        func node(states: [Bool] = [], moves: [Bool] = [], trigger: [Bool] = []) -> TemporalNode {
            .init(kind: clause.kind, children: clause.children, states: states, moves: moves, trigger: trigger)
        }
        switch property {
        case .always(let predicate):
            var states = Array(repeating: false, count: ordered.count)
            var moves = Array(repeating: false, count: edges.count)
            for slot in ordered.indices where region.members[slot] {
                let source = ordered[slot]
                if safety {
                    states[slot] = try predicate(source, source)
                    if !states[slot] { continue }
                }
                for edge in offsets[slot]..<offsets[slot + 1] {
                    moves[edge] = try predicate(source, edges[edge].target)
                    if safety && !moves[edge] { break }
                }
                if !safety { states[slot] = try predicate(source, source) }
            }
            return node(states: states, moves: moves)
        case .eventually(let predicate), .alwaysEventually(let predicate), .eventuallyAlways(let predicate):
            return try node(states: bits(predicate))
        case .leadsTo(let trigger, let target):
            let states = try bits(target)
            return try node(states: states, trigger: bits(trigger))
        case .eventuallyIfEver(let trigger, let target):
            if triggerOnly { return try node(trigger: bits(trigger)) }
            return try node(states: bits(target))
        case .conditional(let predicate, _, _):
            return try node(trigger: bits(predicate))
        case .all:
            return node()
        }
    }

    private func witness(_ trace: Trace) -> FairLassoWitness<State, Action?>? {
        guard let root = trace.path.last, !trace.loop.isEmpty else { return nil }
        return .init(prefix: trace.path.map(state), cycle: ([root] + trace.loop).map(state),
                     prefixActions: trace.edges.prefix(trace.path.count - 1).map(action),
                     cycleActions: trace.edges.suffix(trace.loop.count).map(action))
    }

    private func state(_ number: Int) -> State { ordered[number - 1] }
    private func action(_ number: Int) -> Action? { number == 0 ? nil : edges[number - 1].action }

    private func analysis(_ result: TemporalResult, enabledActions: [String: [State: Bool]])
        -> TemporalAnalysis<State, Action?> {
        let trace = result.trace
        let status: TemporalAnalysisStatus
        let reason: TemporalDiagnosticReason
        switch result.status {
        case .satisfied:
            status = .satisfied
            reason = .satisfied
        case .unavailable:
            status = .unavailable
            reason = .fairnessUnavailable
        case .vacuous:
            status = .vacuous
            reason = .noFairBehavior
        case .violated:
            status = .violated
            reason = trace.loop.isEmpty ? .violatingSafetyPrefix : .violatingFairLasso
        }
        let prefix: TemporalSafetyPrefix<State, Action?>? = reason == .violatingSafetyPrefix
            ? .init(states: trace.path.map(state), actions: trace.edges.map(action)) : nil
        func decode(_ group: Set<Int>) -> Set<State> { Set(group.map(state)) }
        return .init(status: status, reason: reason, witness: witness(trace), safetyPrefix: prefix,
            enabledActions: enabledActions,
            fairComponents: result.fair.map(decode), rejectedComponents: result.rejected.map(decode),
            conjunct: result.conjunct == 0 ? nil : result.conjunct - 1)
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
}

private extension TemporalCondition {
    var clause: TemporalClause {
        switch self {
        case .always: .init(kind: .always, children: 0)
        case .eventually: .init(kind: .eventually, children: 0)
        case .alwaysEventually: .init(kind: .alwaysEventually, children: 0)
        case .eventuallyAlways: .init(kind: .eventuallyAlways, children: 0)
        case .leadsTo: .init(kind: .leadsTo, children: 0)
        case .eventuallyIfEver: .init(kind: .eventuallyIfEver, children: 0)
        case .all(let children): .init(kind: .all, children: children.count)
        case .conditional: .init(kind: .conditional, children: 2)
        }
    }
}
