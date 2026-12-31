extension Model.Start {
    package var input: Expr {
        switch self {
        case .value(let value), .anyOf(let value): value
        }
    }
}

extension Model {
    /// Each helper reads its own fields and those of every helper it calls.
    package var helperReads: [Set<Int>] {
        Self.helperDependencies(helpers, direct: \.readFields)
    }

    /// The order of stored properties need not match the order of assignments
    /// in `init`. Bind each initial choice before a later value can use it.
    package func initialOrder(reads: [Set<Int>], queries: [Set<Int>]) -> [(index: Int, readsState: Bool)]? {
        let memberQueries = memberOffers.isEmpty ? [] : Self.helperMemberQueries(helpers)
        var dependencies: [Set<Int>] = []
        for field in fields {
            let input = field.start.input
            guard input.queriedActions.isEmpty, input.queriedMembers.isEmpty,
                  input.calledHelpers.allSatisfy({ queries[$0].isEmpty && (memberQueries.isEmpty || memberQueries[$0].isEmpty) })
            else { return nil }
            dependencies.append(input.calledHelpers.reduce(input.readFields) { $0.union(reads[$1]) })
        }
        var waiting = Set(fields.indices)
        var result: [(Int, Bool)] = []
        while !waiting.isEmpty {
            guard let next = fields.indices.first(where: { waiting.contains($0) && dependencies[$0].isDisjoint(with: waiting) })
            else { return nil }
            waiting.remove(next)
            result.append((next, !dependencies[next].isEmpty))
        }
        return result
    }
}
