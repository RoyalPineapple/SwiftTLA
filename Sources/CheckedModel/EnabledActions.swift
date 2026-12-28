extension Expr {
    package var queriedActions: Set<Int> {
        var result = children.reduce(into: Set<Int>()) { $0.formUnion($1.queriedActions) }
        if case .enabled(let id, _, _) = kind { result.insert(id.index) }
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

    package var calledHelpers: Set<Int> {
        inputs.reduce(into: Set<Int>()) { $0.formUnion($1.calledHelpers) }
    }
}

extension Model {
    /// Follow calls through computed properties as well as direct queries.
    package static func helperQueries(_ helpers: [Helper]) -> [Set<Int>] {
        helperDependencies(helpers, direct: \.queriedActions)
    }

    /// Includes queries in a returned value, even when the action has no writes.
    package static func actionQueries(_ actions: [Action], queries: [Set<Int>]) -> [Set<Int>] {
        actions.map { action in
            action.calledHelpers.reduce(into: action.queriedActions) { result, helper in
                if queries.indices.contains(helper) { result.formUnion(queries[helper]) }
            }
        }
    }

    /// An action must be defined before a query about it. A cycle has no first query to answer.
    package static func actionOrder(_ actions: [Action], queries: [Set<Int>]) -> [Int]? {
        let dependencies = actionQueries(actions, queries: queries)
        var waiting = Set(actions.indices)
        var order: [Int] = []
        while !waiting.isEmpty {
            let ready = actions.indices.filter { waiting.contains($0) && dependencies[$0].isDisjoint(with: waiting) }
            guard !ready.isEmpty else { return nil }
            waiting.subtract(ready)
            order += ready
        }
        return order
    }
}
