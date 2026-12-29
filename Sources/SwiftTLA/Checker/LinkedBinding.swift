import Foundation

extension LinkedSearch {
    /// An owner depends on the child's public behavior, including the binding
    /// between each start and its stable class, never on a private representative.
    enum Boundary: Sendable {
        case linked(Data, [SystemMemberState: Int])
        case owned(LinkedSearch)
        case unavailable

        init(_ table: Table?) {
            guard let table, let behavior = table.evidence,
                  table.ordered.count == behavior.classes.count else {
                self = .unavailable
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
            default: throw LinkedPlanError.unsupported
            }
        }
    }

    func archiveKey(_ state: SystemMemberState) throws -> TLAStateProjection {
        guard let snapshot = state.base?.snapshot as? SystemSnapshot else { return try state.reductionProjection() }
        var entries: [TLAStateProjection.Entry] = []
        func append(_ name: String, _ value: TLAValue) throws {
            guard let token = TLAStateProjection.Token(validating: name) else { throw LinkedPlanError.invalid }
            entries.append(.init(token: token, value: value))
        }
        // The owner no longer occupies a member slot. Keep its own stored
        // fields in the witness key, separate from the children's classes.
        guard let provider = state.base as? any LinkedProvider else { throw LinkedPlanError.unsupported }
        let fields = try provider.ownerFields()
        if !fields.isEmpty { try append("owner", .record(TLARecord(fields))) }
        for (index, member) in snapshot.members.enumerated() {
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
        for (index, queue) in snapshot.queues.enumerated() {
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
            let candidate = try LinkedArchive.Row(row)
            guard candidate.observation == archive.rows[position].observation,
                  Set(candidate.edges) == Set(archive.rows[position].edges) else { throw LinkedPlanError.invalid }
            order[position] = index
        }
        return order
    }

}

extension LinkedArchive {
    /// Rebuild typed representatives from this revision's starts and one recorded
    /// incoming edge per key. A cached row never supplies an executable queue.
    func rebind(node: LinkedNode, keys: [TLAStateProjection], children: LinkedSearch) throws -> [SystemMemberState] {
        var bound: [Int: SystemMemberState] = [:]
        for state in node.starts {
            let key = try children.project(state)
            let value = try children.archiveKey(key)
            guard let index = starts.first(where: { keys[$0] == value }) else { throw LinkedPlanError.invalid }
            bound[index] = key
        }
        guard bound.count == starts.count else { throw LinkedPlanError.invalid }

        func bind<M: SystemMemberMachine>(_ machine: M, edges: [Edge]) throws {
            var names: [FormalActionCall: M.Action] = [:]
            var refused: Set<FormalActionCall> = []
            let inputs = Set(edges.filter { $0.inside == nil }.map { $0.call.restored })
            let steps = Set(edges.compactMap(\.inside))
            try visitMember(machine, input: inputs.contains, inside: steps.contains, names: &names,
                            refused: &refused) { label, next in
                let key = try children.project(next)
                let value = try children.archiveKey(key)
                let effects = try node.visible(label.outputs).map(Effect.init)
                for edge in edges where edge.move == label.move && edge.outputs == effects && keys[edge.target] == value {
                    bound[edge.target] = key
                }
            }
        }

        for index in rows.indices {
            try LaneCancellation.check()
            guard let machine = bound[index]?.base else { throw LinkedPlanError.invalid }
            let missing = rows[index].edges.filter { bound[$0.target] == nil }
            if !missing.isEmpty { try bind(machine, edges: missing) }
            guard missing.allSatisfy({ bound[$0.target] != nil }) else { throw LinkedPlanError.invalid }
        }
        let result = rows.indices.compactMap { bound[$0] }
        guard result.count == rows.count else { throw LinkedPlanError.invalid }
        return result
    }
}
