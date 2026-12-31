import Foundation

extension LinkedSearch {
    /// An owner depends on the child's public behavior, including the binding
    /// between each start and its stable class, never on a private representative.
    enum Boundary: Sendable {
        case linked(Data, [SystemMemberState: Int])
        case owned(LinkedSearch)
        case unavailable(String)

        init(_ analysis: Analysis, role: String) {
            guard let table = analysis.table, let behavior = table.evidence,
                  table.ordered.count == behavior.classes.count else {
                let reason = analysis.fallback ?? "no validated reduction evidence"
                self = .unavailable("linked member \(role) requires concrete states (\(reason))")
                return
            }
            self = .linked(behavior.data, Dictionary(uniqueKeysWithValues: zip(table.ordered, behavior.classes)))
        }
    }

    func dependencies() throws -> [Data] {
        try boundaries.keys.sorted().flatMap { index -> [Data] in
            switch boundaries[index] {
            case .linked(let data, _): return [data]
            case .owned(let children): return try children.dependencies()
            case .unavailable(let reason): throw LinkedPlanError.missingDependency(reason)
            case nil: throw LinkedPlanError.invalid
            }
        }
    }

    func archiveKey(_ state: SystemMemberState) throws -> TLAStateProjection {
        guard let snapshot = state.base as? any LinkedProvider else { return try state.reductionProjection() }
        var entries: [TLAStateProjection.Entry] = []
        func append(_ name: String, _ value: TLAValue) throws {
            guard let token = TLAStateProjection.Token(validating: name) else { throw LinkedPlanError.invalid }
            entries.append(.init(token: token, value: value))
        }
        // The owner no longer occupies a member slot. Keep its own stored
        // fields in the witness key, separate from the children's classes.
        let fields = try snapshot.ownerFields()
        if !fields.isEmpty { try append("owner", .record(TLARecord(fields))) }
        let members = snapshot.members
        for (index, member) in members.enumerated() {
            let local: TLAStateProjection
            switch boundaries[index] {
            case .linked(_, let classes):
                guard let id = classes[member] else { throw LinkedPlanError.outsideDomain }
                try append("member\(index)", .int(id))
                continue
            case .owned(let children): local = try children.archiveKey(member)
            case .unavailable: throw LinkedPlanError.unsupported
            case nil: local = try member.reductionProjection()
            }
            let fields = local.entries.map { TLARecord.Field($0.token.description, $0.value) }
            try append("member\(index)", .record(TLARecord(fields)))
        }
        for (index, queue) in snapshot.queues(for: members).enumerated() {
            let messages = try queue.pending.map { message in
                guard message.copyNumber == nil, message.retirement == nil else { throw LinkedPlanError.unsupported }
                return try message.formalValue
            }
            try append("queue\(index)", .tuple(messages))
        }
        return try TLAStateProjection(validating: entries)
    }
}

extension LinkedArchive.Validated {
    /// When the current check has already visited every row, use its typed witnesses
    /// directly. The archive can have a different traversal order, but no different moves.
    func checkedOrder(graph: LinkedGraph, keys: [TLAStateProjection]) throws -> [Int] {
        let archived = projections
        guard graph.complete, !graph.starts.isEmpty, graph.rows.count == keys.count,
              keys.count == archived.count, Set(keys).count == keys.count else { throw LinkedPlanError.invalid }
        let positions = Dictionary(uniqueKeysWithValues: zip(archived, archived.indices))
        let targets = try keys.map { key -> Int in
            guard let index = positions[key] else { throw LinkedPlanError.invalid }
            return index
        }
        guard graph.starts.allSatisfy(targets.indices.contains),
              Set(graph.starts.map { targets[$0] }) == Set(archive.starts) else { throw LinkedPlanError.invalid }
        var order = targets
        for (index, position) in targets.enumerated() {
            try LaneCancellation.check()
            var row = graph.rows[index]
            row.edges = try row.edges.map { edge in
                guard targets.indices.contains(edge.target) else { throw LinkedPlanError.invalid }
                return .init(label: edge.label, target: targets[edge.target])
            }
            try check(row, at: position)
            order[position] = index
        }
        return order
    }

    fileprivate func check(_ row: LinkedGraph.Row, at position: Int) throws {
        let candidate = try LinkedArchive.Row(row)
        let stored = archive.rows[position]
        guard candidate.observation == stored.observation,
              Set(candidate.edges) == Set(stored.edges) else { throw LinkedPlanError.invalid }
    }
}

extension LinkedArchive {
    func table(keys: [SystemMemberState], evidence: Validated) throws -> LinkedSearch.Table {
        try LinkedSearch.bind(keys: keys, mapping: mapping, evidence: evidence) { index in
            let row = rows[index]
            return Set(row.refused.map(\.restored)).union(row.edges.compactMap { edge in
                edge.inside == nil ? edge.call.restored : nil
            })
        }
    }

    /// The archive supplies only identities and labels. Install current starts, then
    /// bind each reachable target while validating its predecessor's complete row.
    func rebind<M: SystemMemberMachine>(
        _ first: M, node: LinkedNode, children: LinkedSearch
    ) throws -> LinkedSearch.Table {
        let (evidence, order) = try validated()
        let projections = evidence.projections
        let positions = Dictionary(uniqueKeysWithValues: zip(projections, projections.indices))
        var bound = [SystemMemberState?](repeating: nil, count: projections.count)
        func bind(_ state: SystemMemberState) throws -> Int {
            let key = try children.project(state)
            guard try key.machine(as: M.self).hasSameConfiguration(as: first),
                  let id = positions[try children.archiveKey(key)] else { throw LinkedPlanError.invalid }
            if let prior = bound[id] {
                guard prior == key else { throw LinkedPlanError.invalid }
            } else {
                bound[id] = key
            }
            return id
        }
        guard try Set(node.starts.map(bind)) == Set(starts) else { throw LinkedPlanError.invalid }
        var names: [FormalActionCall: M.Action] = [:]
        for index in order {
            try LaneCancellation.check()
            guard let state = bound[index] else { throw LinkedPlanError.invalid }
            let row = try memberRow(state, node: node, as: M.self, names: &names) { label, next in
                let visible = LinkedInteraction(role: label.role, copy: label.copy, move: label.move, outputs: node.visible(label.outputs))
                return .init(label: visible, target: try bind(next))
            }
            try evidence.check(row, at: index)
        }
        let keys = bound.compactMap { $0 }
        guard keys.count == projections.count else { throw LinkedPlanError.invalid }
        return try table(keys: keys, evidence: evidence)
    }
}
