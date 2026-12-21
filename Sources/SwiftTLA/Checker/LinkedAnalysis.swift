import Foundation

extension LinkedSearch {
    struct Analysis {
        var origin: String?
        var receipt: LinkedReductionSummary?
        var table: Table?
        var discovered: Int?
        var partitioned = false
        var states = 0
        var edges = 0
        var fallback: String?

        init(fallback: String) { self.fallback = fallback }

        private init(_ node: LinkedNode) { origin = node.path }

        /// One batch has identical local code, configuration and legal starts. Cache by
        /// exact observation and input scope before forming the open graph of misses.
        static func prepare(_ nodes: [LinkedNode], children: LinkedSearch, limit: Int,
                            storage: (any LinkedReductionStore)?, captured: LinkedMaterial? = nil) throws -> [Self] {
            try Task.checkCancellation()
            var results = nodes.map(Self.init)
            let scopes = nodes.compactMap { node -> LinkedScope? in
                guard storage != nil, let machine = node.starts.first?.base else { return nil }
                return try? LinkedScope(node: node, machine: machine, children: children, limit: limit)
            }
            if let storage, scopes.count == nodes.count {
                let receipts = try storage.resolve(keys: scopes.map(\.key), accept: { index, payload in
                    try Task.checkCancellation()
                    guard let table = try? scopes[index].restore(payload, node: nodes[index], children: children, captured: captured)
                    else { return false }
                    results[index].install(table)
                    return true
                }, build: { missing in
                    try explore(nodes, missing: missing, children: children, limit: limit, results: &results, captured: captured)
                    var payloads: [Int: Data] = [:]
                    for index in missing {
                        if let archive = results[index].table?.evidence?.archive {
                            payloads[index] = try? scopes[index].encode(archive)
                        }
                    }
                    return payloads
                })
                for (index, item) in receipts.enumerated() {
                    let result = results[index]
                    guard let table = result.table else { continue }
                    results[index].receipt = LinkedReductionSummary(
                        handle: item.handle, behavior: table.evidence.map { storage.digest($0.data) }, loaded: item.loaded,
                        built: result.discovered != nil, partitioned: result.partitioned, bytes: item.bytes,
                        states: result.states, edges: result.edges, classes: table.classes,
                        operations: nodes[index].route?.operations?.sorted())
                }
            } else {
                try explore(nodes, missing: Array(nodes.indices), children: children, limit: limit, results: &results, captured: captured)
            }
            try Task.checkCancellation()
            return results
        }

        private mutating func install(_ found: Table) {
            table = found
            states = found.ordered.count
            if let archive = found.evidence?.archive { edges = archive.rows.reduce(0) { $0 + $1.edges.count } }
            if found.classes == states { fallback = "no equivalent states" }
        }

        private static func explore(_ nodes: [LinkedNode], missing: [Int], children: LinkedSearch,
                                    limit: Int, results: inout [Self], captured: LinkedMaterial?) throws {
            guard let first = missing.first else { return }
            var union = nodes[first]
            guard let machine = union.starts.first?.base else { throw LinkedPlanError.invalid }
            for index in missing.dropFirst() {
                union.selection.formUnion(nodes[index].selection)
                if let before = union.route?.operations, let extra = nodes[index].route?.operations {
                    union.route?.operations = before.union(extra)
                } else {
                    union.route?.operations = nil
                }
            }
            var graph = LinkedGraph(starts: [], rows: [], complete: false)
            let keys: [SystemMemberState]
            do {
                if let captured {
                    graph = captured.graph
                    keys = captured.keys
                } else {
                    keys = try discoverMember(machine, node: union, children: children, limit: limit, graph: &graph)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                for index in missing { results[index].fallback = String(describing: error) }
                results[first].discovered = graph.rows.count
                return
            }
            results[first].discovered = keys.count
            for index in missing {
                try Task.checkCancellation()
                do {
                    let (local, positions) = try graph.restricted(to: nodes[index])
                    results[index].states = local.rows.count
                    results[index].edges = local.rows.reduce(0) { $0 + $1.edges.count }
                    let table = try LinkedSearch.validate(local, keys: positions.map { keys[$0] }, children: children)
                    results[index].partitioned = true
                    results[index].install(table)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    results[index].fallback = String(describing: error)
                }
            }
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
        let outgoing = rows.map { row in
            row.edges.filter { edge in
                if case .input(let call) = edge.label.move { return permits(call) }
                return true
            }
        }
        let order = try Self.reachable(starts: starts, outgoing: outgoing)
        let ids = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        var local = LinkedGraph(starts: Set(0..<starts.count), rows: [], complete: true)
        for source in order {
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
