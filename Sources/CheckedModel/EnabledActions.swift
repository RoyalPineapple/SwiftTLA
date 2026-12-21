extension Expr {
    package var queriedActions: Set<Int> {
        var result = children.reduce(into: Set<Int>()) { $0.formUnion($1.queriedActions) }
        if case .enabled(let id, _) = kind { result.insert(id.index) }
        return result
    }
}

extension Model.Action {
    private var inputs: [Expr] {
        body.flatMap(\.expressions) + parameters.compactMap {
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
        var queries = helpers.map { $0.value.queriedActions }
        var changed = true
        while changed {
            changed = false
            for (index, helper) in helpers.enumerated() {
                let previous = queries[index]
                for called in helper.value.calledHelpers where queries.indices.contains(called) {
                    let child = queries[called]
                    queries[index].formUnion(child)
                }
                if previous != queries[index] { changed = true }
            }
        }
        return queries
    }

    /// An action must be defined before a query about it. A cycle has no first query to answer.
    package static func actionOrder(_ actions: [Action], queries: [Set<Int>]) -> [Int]? {
        let dependencies = actions.map { action in
            action.calledHelpers.reduce(into: action.queriedActions) { result, helper in
                if queries.indices.contains(helper) { result.formUnion(queries[helper]) }
            }
        }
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
