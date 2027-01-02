extension Expr {
    package var queriedActions: Set<Int> {
        var result = children.reduce(into: Set<Int>()) { $0.formUnion($1.queriedActions) }
        if case .enabled(let id, _) = kind { result.insert(id.index) }
        return result
    }

    package var queriedMembers: Set<Int> {
        var result = children.reduce(into: Set<Int>()) { $0.formUnion($1.queriedMembers) }
        if case .memberEnabled(let id, _) = kind { result.insert(id.index) }
        return result
    }
}

extension Model.Action {
    var inputs: [Expr] {
        body.flatMap(\.expressions) + [result].compactMap { $0 } + parameters.compactMap {
            if case .members(let values) = $0.domain { return values }
            return nil
        }
    }

    package var queriedActions: Set<Int> {
        inputs.reduce(into: Set<Int>()) { $0.formUnion($1.queriedActions) }
    }

    package var queriedMembers: Set<Int> {
        inputs.reduce(into: Set<Int>()) { $0.formUnion($1.queriedMembers) }
    }

    package var calledHelpers: Set<Int> {
        inputs.reduce(into: Set<Int>()) { $0.formUnion($1.calledHelpers) }
    }
}

extension Model {
    /// Follow calls through computed properties as well as direct queries.
    package static func helperQueries(_ helpers: [Helper]) -> [Set<Int>] {
        helperDependencies(helpers, direct: \.queriedActions)
    }

    package static func helperMemberQueries(_ helpers: [Helper]) -> [Set<Int>] {
        helperDependencies(helpers, direct: \.queriedMembers)
    }

    /// Includes queries in a returned value, even when the action has no writes.
    package static func actionQueries(_ actions: [Action], queries: [Set<Int>]) -> [Set<Int>] {
        dependencies(actions, queries: queries, direct: \.queriedActions)
    }

    private static func dependencies(_ actions: [Action], queries: [Set<Int>], direct: KeyPath<Action, Set<Int>>) -> [Set<Int>] {
        actions.map { action in
            action.calledHelpers.reduce(into: action[keyPath: direct]) { result, helper in
                if queries.indices.contains(helper) { result.formUnion(queries[helper]) }
            }
        }
    }

    /// An action must be defined before a query about it. A cycle has no first query to answer.
    package static func actionOrder(_ actions: [Action], queries: [Set<Int>]) -> [Int]? {
        order(actionQueries(actions, queries: queries))
    }

    /// Check both ID spaces together so that cycles through nested members are rejected.
    /// These offsets are local to the dependency graph, never executable action IDs.
    func acyclicQueries(_ queries: [Set<Int>]) -> Bool {
        guard !memberOffers.isEmpty else { return Self.actionOrder(actions, queries: queries) != nil }
        let declarations = actions + memberOffers
        var edges = Self.actionQueries(declarations, queries: queries)
        let members = Self.dependencies(declarations, queries: Self.helperMemberQueries(helpers), direct: \.queriedMembers)
        for index in members.indices {
            edges[index].formUnion(members[index].map { actions.count + $0 })
        }
        return Self.order(edges) != nil
    }

    private static func order(_ dependencies: [Set<Int>]) -> [Int]? {
        var waiting = Set(dependencies.indices)
        var order: [Int] = []
        while !waiting.isEmpty {
            let ready = dependencies.indices.filter { waiting.contains($0) && dependencies[$0].isDisjoint(with: waiting) }
            guard !ready.isEmpty else { return nil }
            waiting.subtract(ready)
            order += ready
        }
        return order
    }
}

extension Model {
    /// The actions whose enabledness the model reads: in a claim, a temporal claim, a refinement, a helper, or another
    /// action's body, domain or fairness projection. A fairness promise itself reads none: the checker judges it on
    /// the graph of states it has already built.
    package var actionsWhoseEnablednessIsRead: Set<Int> {
        var read = Set<Int>()
        for claim in claims { read.formUnion(claim.condition.queriedActions) }
        for temporal in temporals { read.formUnion(temporal.shape.observations.flatMap(\.queriedActions)) }
        for refinement in refinements { read.formUnion((refinement.settings + refinement.fields).flatMap(\.queriedActions)) }
        for helper in helpers { read.formUnion(helper.value.queriedActions) }
        for action in actions {
            read.formUnion(action.queriedActions)
            read.formUnion(action.fairnessProjection?.queriedActions ?? [])
        }
        return read
    }
}

extension Model {
    /// Whether the action at `index` asks whether some action is enabled: in its body, its domains or a helper it calls.
    package func asksEnabledness(actionAt index: Int) -> Bool {
        !Self.actionQueries([actions[index]], queries: Self.helperQueries(helpers))[0].isEmpty
    }
}

extension Model {
    /// Whether a check reads each arrival: a claim that holds in every state or on every move, or an `assert` that a
    /// step or a process turn reaches.
    package var hasArrivalClaims: Bool {
        claims.contains { [.invariant, .constraint, .actionConstraint, .step].contains($0.role) }
            || processes.contains { !($0.plan?.turnAssertions.isEmpty ?? true) }
    }
}

extension Model.Temporal {
    /// Whether the claim asks if one of `actions` is enabled, directly or through a helper of `model` it calls.
    package func asksEnabledness(ofAnyOf actions: Set<Int>, in model: Model) -> Bool {
        let queries = Model.helperQueries(model.helpers)
        return shape.observations.contains { expression in
            let asked = expression.calledHelpers.reduce(into: expression.queriedActions) { result, helper in
                if queries.indices.contains(helper) { result.formUnion(queries[helper]) }
            }
            return !asked.isDisjoint(with: actions)
        }
    }
}

extension Model {
    /// The actions that are the turns of the model's processes: a process takes them; nothing sends them.
    package var processTurns: Set<Int> { Set(processes.flatMap(\.steps)) }
}
