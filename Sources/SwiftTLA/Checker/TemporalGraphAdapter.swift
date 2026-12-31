/// Converts the author's graph and predicates into the numbered inputs of the owned temporal searches.
/// State and edge numbers are one-based. Zero is reserved for an implicit stutter.
package struct TemporalGraphAdapter<State: Hashable & Sendable, Action: Hashable & Sendable, Scope: Hashable & Sendable>: Sendable {
    private let topologyValid: Bool
    private let actionsValid: Bool
    private let stateOrder: @Sendable (State, State) -> Bool
    private let ordered: [State]
    private let number: @Sendable (State) -> Int?
    private let offsets: [Int]
    /// One-based physical slot for each judge move whose row needed filtering or ordering.
    /// The common, unchanged view borrows the numbered columns without a permutation.
    private let slots: [Int]?
    private let actionAt: @Sendable (Int) -> Action?
    private let targets: [Int]
    private let stateRanks: [Int]
    private let actionRanks: [Int]
    private let promises: Fairness
    private let scopes: [Scope]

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

        // Equal ordering ranks never merge distinct identities. Row sorting is stable on exact ties.
        let ordered = states.sorted(by: stateOrder)
        let numbers = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset + 1) })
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
        let rowActions = edges.map(\.action)
        self.init(ordered: ordered, number: { numbers[$0] }, offsets: offsets, targets: targets,
                  valid: valid, known: known, stateOrder: stateOrder, actionRanks: [stutter] + rowActions.map { move in
                      move.flatMap { actionRanks[$0] } ?? stutter
                  }, slots: nil, actionAt: { rowActions[$0] }, fairness: fairness,
                  enabledness: enabledness.map { table in { scope, state in table[scope]?[state] == true } },
                  takes: { slot, source, target, scope in
                      rowActions[slot].map { matches($0, scope) && changes(source, target, scope) } ?? false
                  })
    }

    private static func validTopology(_ graph: StateGraph, redirects: Set<Int>) -> Bool {
        let offsets = graph.offsets
        guard graph.count >= 0, !offsets.isEmpty, graph.count == offsets.count - 1,
              offsets.first == 0, offsets.last == graph.targets.count else { return false }
        for index in offsets.indices.dropFirst() where offsets[index - 1] > offsets[index] { return false }
        for target in graph.targets where target <= 0 || target > graph.count { return false }
        for slot in redirects where !graph.targets.indices.contains(slot) { return false }
        return true
    }

    /// Explore already numbered the states and stored each occurrence. A VIEW redirect
    /// stays in the public graph but cannot supply a concrete successor or a replay.
    package init(
        graph: StateGraph, actions: [Action], redirects: Set<Int>,
        fairness: [(scope: Scope, isStrong: Bool)],
        takes: (_ slot: Int, _ source: Int, _ scope: Scope) throws -> Bool,
        actionOrder: @escaping @Sendable (Action, Action) -> Bool,
        enabledness: ((Scope, Int) -> Bool)? = nil
    ) rethrows where State == Int {
        let valid = Self.validTopology(graph, redirects: redirects)
        let known = graph.targets.count == actions.count
        let states = Array(0..<max(0, graph.count))
        let validStates = states.indices
        let labels = Set(actions).sorted(by: actionOrder)
        let ranks = Dictionary(uniqueKeysWithValues: zip(labels, Self.ranks(labels, by: actionOrder)))
        // Judge rows follow the same stable order as graph queries. Find the first
        // change before allocating any projected rows. Exact duplicates keep both slots.
        let grades = actions.map { ranks[$0]! }
        func precedes(_ left: Int, _ right: Int) -> Bool {
            grades[left] == grades[right] ? graph.targets[left] < graph.targets[right] : grades[left] < grades[right]
        }
        let usable = valid && known
        var slots: [Int]?
        var rows: [Int] = [0]
        if usable {
            for source in states {
                let row = graph.offsets[source]..<graph.offsets[source + 1]
                if slots == nil {
                    let changed = row.contains { slot in
                        redirects.contains(slot) || (slot > row.lowerBound && precedes(slot, slot - 1))
                    }
                    guard changed else { continue }
                    slots = Array(0..<row.lowerBound)
                    rows = Array(graph.offsets.prefix(source + 1))
                }
                slots?.append(contentsOf: row.filter { !redirects.contains($0) }.sorted(by: precedes))
                rows.append(slots?.count ?? 0)
            }
        }
        // Zero remains the implicit stutter. The original arrays still own action identity.
        let order = slots
        let stutter = labels.count + 1
        try self.init(ordered: states, number: { validStates.contains($0) ? $0 + 1 : nil },
                  offsets: usable ? (order == nil ? graph.offsets : rows) : Array(repeating: 0, count: states.count + 1),
                  targets: usable ? (order?.map { graph.targets[$0] } ?? graph.targets) : [],
                  valid: valid, known: known, stateOrder: { $0 < $1 },
                  actionRanks: [stutter] + (order?.map { grades[$0] } ?? grades), slots: order,
                  actionAt: { actions[$0] }, fairness: fairness, enabledness: enabledness,
                  takes: { slot, source, _, scope in try takes(slot, source, scope) })
    }

    private init(
        ordered: [State], number: @escaping @Sendable (State) -> Int?, offsets: [Int], targets: [Int],
        valid: Bool, known: Bool, stateOrder: @escaping @Sendable (State, State) -> Bool,
        actionRanks: [Int], slots: [Int]?, actionAt: @escaping @Sendable (Int) -> Action?,
        fairness: [(scope: Scope, isStrong: Bool)], enabledness: ((Scope, State) -> Bool)?,
        takes: (Int, State, State, Scope) throws -> Bool
    ) rethrows {
        self.ordered = ordered
        self.number = number
        self.stateOrder = stateOrder
        self.offsets = offsets
        self.targets = targets
        self.slots = slots
        self.actionAt = actionAt
        self.stateRanks = Self.ranks(ordered, by: stateOrder)
        self.actionRanks = actionRanks
        topologyValid = valid
        actionsValid = known

        scopes = fairness.map(\.scope)
        let width = fairness.count
        var taking = Array(repeating: false, count: targets.count * width)
        var enabled = Array(repeating: false, count: ordered.count * width)
        // The judge numbers a row by action rank. Observe in declaration and
        // physical order so this numbering can never choose the first error.
        for (index, rule) in fairness.enumerated() {
            let scope = rule.scope
            for (row, source) in ordered.enumerated() {
                let state = row * width + index
                enabled[state] = enabledness?(scope, source) == true
                func inspect(_ edge: Int) throws {
                    let fact = try takes(slots?[edge] ?? edge, source, ordered[targets[edge] - 1], scope)
                    taking[edge * width + index] = fact
                    if fact && enabledness == nil { enabled[state] = true }
                }
                let range = offsets[row]..<offsets[row + 1]
                if let slots, range.count > 1 {
                    for edge in range.sorted(by: { slots[$0] < slots[$1] }) { try inspect(edge) }
                } else {
                    for edge in range { try inspect(edge) }
                }
            }
        }
        promises = Fairness(strong: fairness.map(\.isStrong), takes: taking, enabled: enabled)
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
        let initialsValid = isComplete && !initialStates.isEmpty && initialStates.allSatisfy { number($0) != nil }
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
        try evaluate(property, initialStates: initialStates, isComplete: isComplete,
                     checkSafetyPrefixes: checkSafetyPrefixes, fairnessAvailable: fairnessAvailable,
                     renderScope: renderScope).report
    }

    /// Keep the exact occurrence selected by the authored judge. Repeated equal
    /// actions and endpoints cannot reconstruct an edge's physical ordinal.
    package func evaluate(
        _ property: TemporalCondition<@Sendable (State, State) throws -> Bool>,
        initialStates: [State],
        isComplete: Bool = true,
        checkSafetyPrefixes: Bool = false,
        finiteSafety: FiniteSafetyReceipt? = nil,
        fairnessAvailable: Bool = true,
        renderScope: (Scope) throws -> String
    ) throws -> (report: TemporalAnalysis<State, Action?>, trace: Trace) {
        try evaluate(bound: property.bound(), initialStates: initialStates, isComplete: isComplete,
                     checkSafetyPrefixes: checkSafetyPrefixes, finiteSafety: finiteSafety,
                     fairnessAvailable: fairnessAvailable, renderScope: renderScope)
    }

    package func evaluate(
        bound property: TemporalCondition<_TemporalPredicate<State>>,
        initialStates: [State],
        isComplete: Bool = true,
        checkSafetyPrefixes: Bool = false,
        finiteSafety: FiniteSafetyReceipt? = nil,
        fairnessAvailable: Bool = true,
        renderScope: (Scope) throws -> String
    ) throws -> (report: TemporalAnalysis<State, Action?>, trace: Trace) {
        var run = CheckerRun.forGraph()
        return try evaluate(bound: property, initialStates: initialStates, isComplete: isComplete,
                            checkSafetyPrefixes: checkSafetyPrefixes, finiteSafety: finiteSafety,
                            fairnessAvailable: fairnessAvailable, using: &run, renderScope: renderScope)
    }

    func evaluate(
        bound property: TemporalCondition<_TemporalPredicate<State>>,
        initialStates: [State],
        isComplete: Bool = true,
        checkSafetyPrefixes: Bool = false,
        finiteSafety: FiniteSafetyReceipt? = nil,
        fairnessAvailable: Bool = true,
        using run: inout CheckerRun, renderScope: (Scope) throws -> String
    ) throws -> (report: TemporalAnalysis<State, Action?>, trace: Trace) {
        if let reason = invalidGraph(initialStates: initialStates, isComplete: isComplete) {
            return (.init(status: .unavailable, reason: reason), Trace(path: [], loop: [], edges: []))
        }
        let (questions, formula) = Self.preorder(property, collected: checkSafetyPrefixes && finiteSafety != nil)
        // Scope names belong to the graph. Resolve them once, when an evaluated
        // fair predicate first needs them, including in an unselected verdict.
        var names: [String: [State: Bool]]?
        func scopeNames() throws -> [String: [State: Bool]] {
            if let names { return names }
            let table = try renderedEnabledness(renderScope: renderScope)
            names = table
            return table
        }
        var readings = finiteSafety?.readings ?? TemporalReadings()
        let result = try judge(initialStates, using: &run, formula: formula, safetyPrefixes: checkSafetyPrefixes,
                               fairnessAvailable: fairnessAvailable, finiteSafety: finiteSafety) { index, region, safety, trigger in
            let node = try observe(questions[index - 1], on: region, safety: safety, triggerOnly: trigger, readings: &readings)
            if node.kind != .conditional && !(safety && node.kind == .always) { _ = try scopeNames() }
            return node
        }
        let collected = checkSafetyPrefixes && finiteSafety != nil && result.trace.loop.isEmpty
        let report = try analysis(result, collected: collected, enabledActions: result.reportsFairness ? scopeNames() : [:])
        return (report, collected ? result.trace : physical(result.trace))
    }

    /// A single state predicate already observed in graph order, with every state a root.
    func evaluateEverywhere(_ leaf: TemporalNode) throws -> (status: TemporalStatus, trace: Trace) {
        guard invalidGraph(initialStates: ordered, isComplete: true) == nil else { throw GraphEvidenceError.invalidTopology }
        guard leaf.kind == .eventually || leaf.kind == .alwaysEventually || leaf.kind == .eventuallyAlways,
              leaf.children == 0, leaf.states.count == ordered.count, leaf.moves.isEmpty, leaf.trigger.isEmpty
        else { throw GraphEvidenceError.incompleteObservation }
        var run = CheckerRun.forGraph()
        let result = try judge(ordered, using: &run, formula: [.init(kind: leaf.kind, children: 0)]) { index, region, safety, trigger in
            guard index == 1, !safety, !trigger, region.members.count == ordered.count, !region.members.contains(false)
            else { throw GraphEvidenceError.incompleteObservation }
            return leaf
        }
        return (result.status, physical(result.trace))
    }

    private func physical(_ trace: Trace) -> Trace {
        guard let slots else { return trace }
        let moves = trace.edges.map { edge in edge == 0 ? 0 : slots[edge - 1] + 1 }
        return Trace(path: trace.path, loop: trace.loop, edges: moves)
    }

    package func hasFairBehavior(initialStates: [State]) throws -> Bool {
        var run = CheckerRun.forGraph()
        let result = try judge(initialStates, using: &run, formula: [.init(kind: .fairBehavior, children: 0)]) { _, _, _, _ in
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
        var run = CheckerRun.forGraph()
        let result = try judge(initialStates, using: &run, formula: [.init(kind: kind, children: 0)]) { _, _, _, _ in
            .init(kind: kind, children: 0,
                  states: ordered.map { enabledStates.contains($0) },
                  moves: ordered.indices.flatMap { row in
                      (offsets[row]..<offsets[row + 1]).map { slot in takesAction(ordered[row], state(targets[slot])) }
                  },
                  trigger: ordered.map { takesAction($0, $0) })
        }
        return witness(result.trace)
    }

    /// The judge owns the traversal. Supply only the observations requested at its current formula node.
    private func judge(_ roots: [State], using run: inout CheckerRun, formula: [TemporalClause], safetyPrefixes: Bool = false,
                       fairnessAvailable: Bool = true, finiteSafety: FiniteSafetyReceipt? = nil,
                       read: (Int, StateSet, Bool, Bool) throws -> TemporalNode) throws -> TemporalResult {
        let graph = StateGraph(count: ordered.count, offsets: offsets, targets: targets,
                               initial: roots.sorted(by: stateOrder).compactMap(number))
        let input = TemporalGraph(graph: graph, fairness: promises, stateRanks: stateRanks, actionRanks: actionRanks)
        var question = try run.ask(.analyze(input: input, formula: formula, safetyPrefixes: safetyPrefixes,
                                            fairnessAvailable: fairnessAvailable))
        var finiteLeaf = 0
        while true {
            let node: TemporalNode
            switch question {
            case .evaluate(let index, let region, let safety):
                if formula[index - 1].kind == .collected {
                    guard safety, let finiteSafety else { throw GraphEvidenceError.incompleteObservation }
                    // Ordered conjunction short-circuits on a violation. No later leaf can be requested.
                    let prefix: Trace
                    if let failure = finiteSafety.failure, failure.leaf == finiteLeaf {
                        prefix = failure.prefix
                    } else {
                        prefix = Trace(path: [], loop: [], edges: [])
                    }
                    finiteLeaf += 1
                    question = try run.ask(.observedPrefix(prefix: prefix))
                    continue
                }
                node = try read(index, region, safety, false)
            case .trigger(let index, let region):
                node = try read(index, region, false, true)
            case .analysis(let result):
                return result
            default: throw ComposedRefusal(action: "unexpected question during temporal judgment")
            }
            question = try run.ask(.observedLeaf(node: node))
        }
    }

    private typealias Predicate = _TemporalPredicate<State>

    /// Only conjunctions carry the unfiltered arrival scope into their children.
    private static func preorder(_ property: TemporalCondition<Predicate>, collected: Bool)
        -> ([TemporalCondition<Predicate>], [TemporalClause]) {
        var pending = [(property, collected)]
        var nodes: [TemporalCondition<Predicate>] = []
        var formula: [TemporalClause] = []
        while let (next, finite) = pending.popLast() {
            nodes.append(next)
            if finite, case .always = next {
                formula.append(.init(kind: .collected, children: 0))
            } else {
                formula.append(next.clause)
            }
            switch next {
            case .all(let children):
                for child in children.reversed() { pending.append((child, finite)) }
            case .conditional(_, let yes, let no):
                pending.append((no, false))
                pending.append((yes, false))
            default: break
            }
        }
        return (nodes, formula)
    }

    private func observe(_ property: TemporalCondition<Predicate>, on region: StateSet,
                         safety: Bool, triggerOnly: Bool, readings: inout TemporalReadings) throws -> TemporalNode {
        let clause = property.clause
        func point(_ predicate: Predicate, _ slot: Int) throws -> Bool {
            predicate.scope == .move ? true : try readings.answer(predicate, at: slot + 1, ordered[slot], ordered[slot], reading: .observation)
        }
        func bits(_ predicate: Predicate) throws -> [Bool] {
            try ordered.indices.map { slot in
                guard region.members[slot] else { return false }
                return try point(predicate, slot)
            }
        }
        func node(states: [Bool] = [], moves: [Bool] = [], trigger: [Bool] = []) -> TemporalNode {
            .init(kind: clause.kind, children: clause.children, states: states, moves: moves, trigger: trigger)
        }
        switch property {
        case .always(let predicate):
            var states = Array(repeating: false, count: ordered.count)
            var moves = Array(repeating: false, count: targets.count)
            for slot in ordered.indices where region.members[slot] {
                let source = ordered[slot]
                if safety || predicate.scope == .state {
                    states[slot] = try point(predicate, slot)
                    if !states[slot] { continue }
                }
                for edge in offsets[slot]..<offsets[slot + 1] {
                    // A state predicate on an outgoing move reads its source.
                    // A move predicate keeps the actual edge ordinal, even on a self loop.
                    moves[edge] = predicate.scope == .state ? states[slot]
                        : try readings.answer(predicate, at: ~(slots?[edge] ?? edge), source, state(targets[edge]), reading: .observation)
                    if safety && !moves[edge] { break }
                }
                if !safety && predicate.scope != .state { states[slot] = try point(predicate, slot) }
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
    private func action(_ number: Int) -> Action? { number == 0 ? nil : actionAt(slots?[number - 1] ?? (number - 1)) }

    private func analysis(_ result: TemporalResult, collected: Bool, enabledActions: [String: [State: Bool]])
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
            ? .init(states: trace.path.map(state), actions: trace.edges.map { collected ? actionAt($0 - 1) : action($0) }) : nil
        func decode(_ group: Set<Int>) -> Set<State> { Set(group.map(state)) }
        return .init(status: status, reason: reason, witness: witness(trace), safetyPrefix: prefix,
            enabledActions: enabledActions,
            fairComponents: result.fair.map(decode), rejectedComponents: result.rejected.map(decode),
            conjunct: result.conjunct == 0 ? nil : result.conjunct - 1)
    }

    private func renderedEnabledness(
        renderScope: (Scope) throws -> String
    ) throws -> [String: [State: Bool]] {
        var rendered: [String: [State: Bool]] = [:]
        for (index, scope) in scopes.enumerated() {
            let name = try renderScope(scope)
            rendered[name] = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { row, state in
                (state, promises.enabled[row * scopes.count + index])
            })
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
