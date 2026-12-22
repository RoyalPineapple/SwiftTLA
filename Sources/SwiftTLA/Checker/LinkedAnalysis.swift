import Foundation

extension LinkedSearch {
    struct Analysis: Sendable {
        var origin: String?
        var receipt: LinkedReductionSummary?
        var table: Table?
        var discovered: Int?
        var refined: Int?
        var ranOut = false
        var partitioned = false
        var states = 0
        var edges = 0
        var fallback: String?

        init(fallback: String) { self.fallback = fallback }

        private init(_ node: LinkedNode) { origin = node.path }

        static func prepare(_ nodes: [LinkedNode], children: LinkedSearch, limit: Int,
                            storage: (any LinkedReductionStore)?, captured: LinkedMaterial? = nil) throws -> [Self] {
            try prepare([nodes], children: children, limit: limit, storage: storage, team: .init(), captured: captured)
        }

        /// Resolve the cache before scheduling. Each batch contains compatible scopes
        /// for one open graph. Every array below keeps the original declaration order.
        static func prepare(_ batches: [[LinkedNode]], children: LinkedSearch, limit: Int, storage: (any LinkedReductionStore)?,
                            team: LinkedPreparation, captured: LinkedMaterial? = nil) throws -> [Self] {
            let nodes = batches.flatMap { $0 }
            let owners = batches.indices.flatMap { Array(repeating: $0, count: batches[$0].count) }
            var results = nodes.map(Self.init)
            let scopes = try team.map(nodes) { node -> LinkedScope? in
                guard storage != nil, let machine = node.starts.first?.base else { return nil }
                return try unlessFailed { try LinkedScope(node: node, machine: machine, children: children, limit: limit) }
            }
            func build(_ missing: [Int]) throws -> [Int: Data] {
                var byOwner = Array(repeating: [Int](), count: batches.count)
                for index in missing { byOwner[owners[index]].append(index) }
                let graphs = try team.map(byOwner) { indices -> Discovery? in
                    guard let first = indices.first else { return nil }
                    if let captured { return .complete(captured) }
                    team.observe?(.discovery(nodes[first].path, true))
                    defer { team.observe?(.discovery(nodes[first].path, false)) }
                    return try discover(indices.map { nodes[$0] }, children: children, limit: limit)
                }
                let completed = try team.map(missing) { index -> (Self, Data?) in
                    let node = nodes[index]
                    guard let discovery = graphs[owners[index]] else { throw LinkedPlanError.invalid }
                    switch discovery {
                    case .failed(let reason, _): return (Self(fallback: reason), nil)
                    case .complete(let material):
                        team.observe?(.partition(node.path, true))
                        defer { team.observe?(.partition(node.path, false)) }
                        // Discovery spent one unit per admitted key. Each member may refine with all that is left.
                        let result = try reduce(material, to: node, children: children, budget: limit - material.keys.count)
                        guard let scope = scopes[index], let archive = result.table?.evidence?.archive else { return (result, nil) }
                        return (result, try? scope.encode(archive))
                    }
                }
                var payloads: [Int: Data] = [:]
                for (index, item) in zip(missing, completed) {
                    results[index] = item.0
                    results[index].origin = nodes[index].path
                    payloads[index] = item.1
                }
                for (indices, graph) in zip(byOwner, graphs) {
                    guard case .complete(let material)? = graph else { continue }
                    for index in chargeInOrder(&results, indices, left: limit - material.keys.count) { payloads[index] = nil }
                }
                for (indices, graph) in zip(byOwner, graphs) {
                    if let first = indices.first { results[first].discovered = graph?.cost }
                }
                return payloads
            }
            if let storage, scopes.contains(where: { $0 != nil }) {
                let receipts = try storage.resolveBatch(keys: scopes.map { $0?.key }, accept: { entries in
                    let restored = try team.map(entries) { entry -> Table? in
                        let (index, payload) = entry
                        return try unlessFailed {
                            try scopes[index]?.restore(payload, node: nodes[index], children: children, captured: captured)
                        }
                    }
                    var accepted: Set<Int> = []
                    for ((index, _), table) in zip(entries, restored) {
                        if let table {
                            results[index].install(table)
                            accepted.insert(index)
                        }
                    }
                    return accepted
                }, build: build)
                for (index, item) in receipts.enumerated() {
                    let result = results[index]
                    guard let table = result.table, scopes[index] != nil else { continue }
                    results[index].receipt = LinkedReductionSummary(
                        handle: item.handle, behavior: table.evidence.map { storage.digest($0.data) }, loaded: item.loaded,
                        built: result.discovered != nil, partitioned: result.partitioned, bytes: item.bytes,
                        states: result.states, edges: result.edges, classes: table.classes,
                        operations: nodes[index].route?.operations?.sorted())
                }
            } else {
                _ = try build(Array(nodes.indices))
            }
            try LaneCancellation.check()
            return results
        }

        /// Stay concrete because refinement needs more than the check's limit leaves, and charge all of it.
        mutating func runOut(examined: Int) {
            table = nil
            partitioned = false
            ranOut = true
            refined = examined
            fallback = String(describing: LinkedPlanError.budget)
        }

        private mutating func install(_ found: Table) {
            table = found
            states = found.ordered.count
            if let archive = found.evidence?.archive { edges = archive.rows.reduce(0) { $0 + $1.edges.count } }
            if found.classes == states { fallback = "no equivalent states" }
        }

        private enum Discovery: Sendable {
            case complete(LinkedMaterial)
            case failed(String, Int)

            var cost: Int {
                switch self {
                case .complete(let material): material.keys.count
                case .failed(_, let count): count
                }
            }
        }

        private static func discover(_ nodes: [LinkedNode], children: LinkedSearch, limit: Int) throws -> Discovery {
            guard var union = nodes.first, let machine = union.starts.first?.base else { throw LinkedPlanError.invalid }
            for node in nodes.dropFirst() {
                union.selection.formUnion(node.selection)
                if let before = union.route?.operations, let extra = node.route?.operations {
                    union.route?.operations = before.union(extra)
                } else {
                    union.route?.operations = nil
                }
            }
            // A row can discover many states before expansion of that row finishes.
            // Recovery charges admitted keys even when no complete graph is returned.
            var keys: [SystemMemberState] = []
            do {
                let graph = try discoverMember(machine, node: union, children: children, limit: limit, keys: &keys)
                return .complete(.init(graph: graph, keys: keys))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .failed(String(describing: error), keys.count)
            }
        }

        private static func reduce(_ material: LinkedMaterial, to node: LinkedNode, children: LinkedSearch, budget: Int) throws -> Self {
            var result = Self(node)
            do {
                let (local, positions) = try material.graph.restricted(to: node)
                result.states = local.rows.count
                result.edges = local.rows.reduce(0) { $0 + $1.edges.count }
                let (table, examined) = try LinkedSearch.validate(local, keys: positions.map { material.keys[$0] }, children: children,
                                                                  budget: budget)
                result.partitioned = true
                result.refined = examined
                result.install(table)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if case LinkedPlanError.budget = error { result.ranOut = true }
                if let failure = error as? LinkedRefinementFailure { result.refined = failure.examined }
                result.fallback = String(describing: error)
            }
            return result
        }

        /// Members of one shared discovery refine at the same time, and the result is the same as if they had refined
        /// one after another in declaration order on one budget. Returns the members that ran out.
        static func chargeInOrder(_ results: inout [Self], _ indices: [Int], left budget: Int) -> [Int] {
            var left = budget
            var ranOut: [Int] = []
            for index in indices where results[index].ranOut || results[index].refined != nil {
                let needed = results[index].refined ?? 0
                if !results[index].ranOut, needed <= left {
                    left -= needed
                } else {
                    results[index].runOut(examined: left)
                    ranOut.append(index)
                    left = 0
                }
            }
            return ranOut
        }
    }
}

extension LinkedGraph {
    /// Restrict before minimization. A mixed history possible only in the open
    /// graph can neither split this owner's classes nor serve as its witness.
    func restricted(to node: LinkedNode) throws -> (LinkedGraph, [Int]) {
        let inputs = node.route?.operations
        func permits(_ call: FormalActionCall) -> Bool { inputs?.contains(call.name) ?? true }
        guard complete, !starts.isEmpty else { throw LinkedPlanError.incomplete }
        let outgoing = try rows.map { row in
            try LaneCancellation.check()
            return row.edges.filter { edge in
                if case .input(let call) = edge.label.move { return permits(call) }
                return true
            }
        }
        let order = try Self.reachable(starts: starts, outgoing: outgoing)
        let ids = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        var local = LinkedGraph(starts: Set(0..<starts.count), rows: [], complete: true)
        for source in order {
            try LaneCancellation.check()
            var row = rows[source]
            row.observation.refused = row.observation.refused.filter(permits)
            row.observation.failed.formIntersection(node.selection)
            row.observation.reached.formIntersection(node.selection)
            // Child projection and pre-enqueue drops can make two concrete alternatives
            // identical. Keep distinct ordered batches and preserve first witness order.
            var seen = Set<Edge>()
            row.edges = try outgoing[source].compactMap { edge in
                guard let target = ids[edge.target] else { throw LinkedPlanError.invalid }
                let original = edge.label
                let label = LinkedInteraction(role: original.role, copy: original.copy, move: original.move, outputs: node.visible(original.outputs))
                let projected = Edge(label: label, target: target)
                return seen.insert(projected).inserted ? projected : nil
            }
            local.rows.append(row)
        }
        return (local, order)
    }

    /// The generated trace machine with no goal visits the whole reachable part.
    static func reachable(starts: Set<Int>, outgoing: [[Edge]]) throws -> [Int] {
        guard starts.allSatisfy(outgoing.indices.contains),
              outgoing.allSatisfy({ row in row.allSatisfy { outgoing.indices.contains($0.target) } })
        else { throw LinkedPlanError.invalid }
        let targets = outgoing.map { row in row.map { $0.target + 1 } }
        let search = try ShortestTraceSearch.run(.init(successors: targets, initial: starts.sorted().map { $0 + 1 }))
        return search.queue.map { $0 - 1 }
    }
}

/// The value of `body`, or nil when it fails for any reason but cancellation, which it passes on.
private func unlessFailed<Value>(_ body: () throws -> Value?) throws -> Value? {
    do {
        return try body()
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        return nil
    }
}
