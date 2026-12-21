import Foundation

/// Counts describe the immediate input graph, which may already use child classes.
public struct LinkedCheckScope: Codable, Equatable, Sendable {
    public let name: String
    public let states: Int
    public let edges: Int
    public let classes: Int
    public let fallback: String?
    public let dependencies: [String]
    public let producers: [String]
    public let handler: String?
    public let capacity: Int
    public let operations: [String]?
    public let reduction: LinkedReductionSummary?
}

package struct LinkedSearch: Sendable {
    struct Table: Sendable {
        let ordered: [SystemMemberState]
        let mapping: [Int]
        var classes: Int { Set(mapping).count }
        var archive: LinkedArchive?
        let projection: [SystemMemberState: SystemMemberState]
    }

    struct Entry: Sendable {
        let path: String
        let index: Int
        let copies: Bool
        let children: LinkedSearch
        let table: Table?
    }

    package private(set) var roles: [LinkedCheckScope] = []
    private var entries: [Entry] = []
    private var boundaries: [LinkedArchive?] = []

    func dependencies() throws -> [Data] {
        try boundaries.map { archive in
            guard let archive else { throw LinkedPlanError.unsupported }
            return try archive.canonicalBehavior().data
        }
    }
    package var reduced: Bool { !entries.isEmpty }
    package private(set) var discoveryStates = 0
    private(set) var analyses = 0

    /// Re-expand private child keys only for the comparison writer. Every concrete
    /// record produced by the original assignment must map to the enclosing class.
    package func comparisonRows() throws -> [(role: String, values: [(TLARecord, Int)])] {
        try entries.compactMap { entry in
            guard !entry.copies, let table = entry.table else { return nil }
            var values: [(TLARecord, Int)] = []
            for (key, block) in zip(table.ordered, table.mapping) {
                for record in try entry.children.records(key) {
                    guard values.count < 512 else { throw LinkedPlanError.incomplete }
                    values.append((record, block))
                }
            }
            return (entry.path, values)
        }
    }

    private func records(_ key: SystemMemberState) throws -> [TLARecord] {
        func project<M: SystemMemberMachine>(_ machine: M) throws -> TLARecord {
            let entries = try machine.formalProjection(of: machine.snapshot).entries
            return TLARecord(entries.map { .init($0.token.description, $0.value) })
        }
        guard let machine = key.base else { throw LinkedPlanError.unsupported }
        if let system = machine as? any LinkedProvider { return try system.comparisonRecords(self) }
        return [try project(machine)]
    }

    func alternatives(at index: Int, key: SystemMemberState) throws -> [TLARecord] {
        guard let entry = entries.first(where: { $0.index == index }) else { return try LinkedSearch().records(key) }
        guard let table = entry.table else { return try entry.children.records(key) }
        var values: [TLARecord] = []
        for original in table.ordered where table.projection[original] == key {
            values += try entry.children.records(original)
            guard values.count <= 512 else { throw LinkedPlanError.incomplete }
        }
        guard !values.isEmpty else { throw LinkedPlanError.outsideDomain }
        return values
    }

    func key(_ snapshot: SystemSnapshot) throws -> SystemSnapshot {
        var members = snapshot.members
        for entry in entries {
            guard members.indices.contains(entry.index) else { throw LinkedPlanError.outsideDomain }
            if entry.copies, let table = entry.table {
                let copies = try members[entry.index].copies.map { copy in
                    guard let witness = table.projection[SystemMemberState(copy.machine)]?.base else { throw LinkedPlanError.outsideDomain }
                    return SystemMemberCopy(number: copy.number, machine: witness)
                }
                members[entry.index] = SystemMemberState(copies: copies)
                continue
            }
            let child = try entry.children.project(members[entry.index])
            if let table = entry.table {
                guard let witness = table.projection[child] else { throw LinkedPlanError.outsideDomain }
                members[entry.index] = witness
            } else {
                members[entry.index] = child
            }
        }
        return SystemSnapshot(members: members, queues: snapshot.queues, configuration: snapshot.configuration)
    }

    func project(_ state: SystemMemberState) throws -> SystemMemberState {
        guard reduced else { return state }
        guard let provider = state.base as? any LinkedProvider else { throw LinkedPlanError.outsideDomain }
        return try provider.projected(by: self)
    }

    /// Intern closed leaf problems before doing any work. The queue, address and current
    /// position stay at the declaration. A composite still executes its own scheduler.
    init(_ nodes: [LinkedNode] = [], reason: String? = nil, limit: Int = 64, storage: (any LinkedReductionStore)? = nil) throws {
        var groups = LeafGroups()
        if reason == nil { try groups.collect(nodes) }
        let leaves = try groups.unique.map { try Analysis($0, children: LinkedSearch(), limit: limit, storage: storage) }
        try self.init(nodes, reason: reason, limit: limit, groups: groups, leaves: leaves, storage: storage)
    }

    private init(_ nodes: [LinkedNode], reason: String?, limit: Int, groups: LeafGroups, leaves: [Analysis],
                 storage: (any LinkedReductionStore)?) throws {
        for node in nodes {
            try Task.checkCancellation()
            let children = try LinkedSearch(node.children, reason: reason, limit: limit, groups: groups, leaves: leaves, storage: storage)
            roles += children.roles
            discoveryStates += children.discoveryStates
            analyses += children.analyses
            var table: Table?
            if let route = node.route {
                let result: Analysis
                if let fallback = reason ?? node.reason {
                    result = Analysis(fallback: fallback)
                } else if let id = groups.byPath[node.path] {
                    result = leaves[id]
                } else {
                    result = try Analysis(node, children: children, limit: limit, storage: storage)
                }
                let built = result.origin == node.path && result.receipt?.loaded != true
                if built {
                    discoveryStates += result.states
                    analyses += 1
                }
                boundaries.append(result.table?.archive)
                table = result.fallback == nil ? result.table : nil
                let dependencies = children.roles.filter { $0.fallback == nil }.map(\.name)
                roles.append(.init(name: node.path, states: result.states, edges: result.edges,
                                   classes: result.table?.classes ?? result.states, fallback: result.fallback,
                                   dependencies: dependencies, producers: route.producers, handler: route.handler, capacity: route.capacity,
                                   operations: route.operations?.sorted(), reduction: result.receipt?.summary(built: built)))
            }
            if table != nil || children.reduced {
                entries.append(Entry(path: node.path, index: node.index, copies: node.copies, children: children, table: table))
            }
        }
    }

    struct Analysis {
        var origin: String?
        var receipt: LinkedReceipt?
        var table: Table?
        var states = 0
        var edges = 0
        var fallback: String?

        init(fallback: String) { self.fallback = fallback }

        init(_ node: LinkedNode, children: LinkedSearch, limit: Int, storage: (any LinkedReductionStore)?) throws {
            try Task.checkCancellation()
            guard let machine = node.starts.first?.base else { throw LinkedPlanError.invalid }
            origin = node.path
            var graph = LinkedGraph(starts: [], rows: [], complete: false)
            var found: Table?
            do {
                func build() throws {
                    found = try discoverMember(machine, node: node, children: children, limit: limit, graph: &graph)
                }
                if let storage, let scope = try? LinkedScope(node: node, machine: machine, children: children, limit: limit) {
                    let result = try storage.resolve(key: scope.key, accept: { payload in
                        try Task.checkCancellation()
                        found = try? scope.restore(payload, node: node, children: children)
                        return found != nil
                    }, build: {
                        try build()
                        return try? found?.archive.map(scope.encode)
                    })
                    let behavior = try? found?.archive?.canonicalBehavior().data
                    receipt = LinkedReceipt(handle: result.handle, loaded: result.loaded, bytes: result.bytes,
                                            behavior: behavior.map(storage.digest))
                } else {
                    try build()
                }
                try Task.checkCancellation()
                guard let found else { throw LinkedPlanError.invalid }
                table = found
                if found.classes == found.ordered.count { fallback = "no equivalent states" }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                fallback = String(describing: error)
            }
            states = table?.ordered.count ?? graph.rows.count
            edges = table?.archive?.rows.reduce(0) { $0 + $1.edges.count } ?? graph.rows.reduce(0) { $0 + $1.edges.count }
        }
    }

    static func validate(_ graph: LinkedGraph, keys: [SystemMemberState]) throws -> Table {
        let relation = try graph.partition()
        guard relation.defect(in: graph) == nil, keys.count == graph.rows.count else { throw LinkedPlanError.invalid }
        var table = try bind(keys: keys, mapping: relation.mapping)
        table.archive = try? LinkedArchive(keys: keys.map { try $0.reductionProjection() }, graph: graph, relation: relation)
        return table
    }

    static func bind(keys: [SystemMemberState], mapping: [Int]) throws -> Table {
        guard mapping.count == keys.count else { throw LinkedPlanError.invalid }
        var witnesses: [Int: SystemMemberState] = [:]
        var projection: [SystemMemberState: SystemMemberState] = [:]
        for (state, block) in zip(keys, mapping) {
            let witness = witnesses[block] ?? state
            witnesses[block] = witness
            projection[state] = witness
        }
        guard projection.count == keys.count else { throw LinkedPlanError.invalid }
        return Table(ordered: keys, mapping: mapping, projection: projection)
    }
}

/// All nodes in this pass inherit one task-local ID domain. Compatible owners share
/// the union of their inputs and observable claims. An unknown domain widens to all inputs.
private struct LeafGroups {
    private struct Key: Hashable {
        let type: ObjectIdentifier
        let first: any SystemMemberMachine
        let starts: Set<SystemMemberState>
        let copies: Bool

        init?(_ node: LinkedNode) {
            guard node.children.isEmpty, let first = node.starts.first?.base, !(first is any LinkedProvider),
                  node.starts.allSatisfy({ Self.sameConfiguration(first, $0.base) }) else { return nil }
            type = ObjectIdentifier(Swift.type(of: first))
            self.first = first
            starts = Set(node.starts)
            copies = node.copies
        }

        // Snapshot equality intentionally omits configuration. Use the same typed
        // comparison as admission, including before comparing two sets of starts.
        private static func sameConfiguration<M: SystemMemberMachine>(_ first: M, _ other: (any SystemMemberMachine)?) -> Bool {
            guard let other = other as? M else { return false }
            return first.hasSameConfiguration(as: other)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.type == rhs.type && lhs.copies == rhs.copies
                && sameConfiguration(lhs.first, rhs.first) && lhs.starts == rhs.starts
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(type)
            hasher.combine(copies)
            hasher.combine(starts)
        }
    }

    private var ids: [Key: Int] = [:]
    private(set) var byPath: [String: Int] = [:]
    private(set) var unique: [LinkedNode] = []

    mutating func collect(_ nodes: [LinkedNode]) throws {
        for node in nodes {
            try Task.checkCancellation()
            try collect(node.children)
            guard node.route != nil, node.reason == nil, let key = Key(node) else { continue }
            let id = ids[key] ?? unique.count
            if id == unique.count {
                ids[key] = id
                unique.append(node)
            } else {
                unique[id].selection.formUnion(node.selection)
                if let before = unique[id].route?.operations, let extra = node.route?.operations {
                    unique[id].route?.operations = before.union(extra)
                } else {
                    unique[id].route?.operations = nil
                }
            }
            guard byPath.updateValue(id, forKey: node.path) == nil else { throw LinkedPlanError.invalid }
        }
    }
}

/// Interactions and property positions are local. Only the enclosing machine assigns a
/// role, copy and caller when it actually executes the transition and records the turn.
/// Saturate the same typed domain the inbox checks on delivery. Use the first concrete
/// witness of each child-projected key for execution, including the real scheduler.
private func discoverMember<M: SystemMemberMachine>(
    _ first: M, node: LinkedNode, children: LinkedSearch, limit: Int, graph: inout LinkedGraph
) throws -> LinkedSearch.Table {
    guard !M.hasActionConstraint, M.hasStateConstraintForReport != true, !M._recordsArrivalCheckingRegisters,
          M.stateConstraintNames.isEmpty, M.actionConstraintNames.isEmpty, M._systemCopyRoles.isEmpty else { throw LinkedPlanError.unsupported }
    var states: [SystemMemberState] = [], keys: [SystemMemberState] = [], ids: [SystemMemberState: Int] = [:]
    func admit(_ state: SystemMemberState) throws -> Int {
        let machine = try state.machine(as: M.self)
        guard machine.hasSameConfiguration(as: first) else { throw LinkedPlanError.unsupported }
        let key = try children.project(state)
        if let id = ids[key] { return id }
        guard states.count < limit else { throw LinkedPlanError.incomplete }
        let id = states.count
        ids[key] = id
        states.append(state)
        keys.append(key)
        return id
    }
    graph.starts = try Set(node.starts.map(admit))
    var work = 0
    var names: [FormalActionCall: M.Action] = [:]
    while graph.rows.count < states.count {
        try Task.checkCancellation()
        let state = states[graph.rows.count]
        let machine = try state.machine(as: M.self)
        var row = LinkedGraph.Row(observation: try node.observe(state), edges: [])
        for action in try machine.actionCandidates() {
            let call: FormalActionCall
            do { call = try M._systemFormalCall(for: action) } catch LinkedDoorError.cannotSend where machine is any LinkedProvider {
                // Scheduled deliveries are not external inputs. Enumerate them below.
                continue
            }
            if let retained = node.route?.operations, !retained.contains(call.name) { continue }
            if let other = names[call], other != action { throw LinkedPlanError.unsupported }
            names[call] = action
            let outcomes = try machine._systemSteps(for: action)
            work += 1 + outcomes.count
            guard work <= 16 * limit else { throw LinkedPlanError.incomplete }
            if outcomes.isEmpty { row.observation.refused.insert(call) }
            for outcome in outcomes {
                let label = LinkedInteraction(role: "", copy: nil, move: .input(call), outputs: outcome.requests)
                row.edges.append(.init(label: label, target: try admit(SystemMemberState(outcome.member))))
            }
        }
        for number in 1..<(M._systemInsideStepCount + 1) {
            let outcomes = try machine._systemInsideSteps(number)
            work += 1 + outcomes.count
            guard work <= 16 * limit else { throw LinkedPlanError.incomplete }
            for outcome in outcomes {
                let call = try machine.formalCall(for: outcome.action)
                let label = LinkedInteraction(role: "", copy: nil, move: .inside(number, call), outputs: outcome.requests)
                row.edges.append(.init(label: label, target: try admit(SystemMemberState(outcome.member))))
            }
        }
        graph.rows.append(row)
    }
    graph.complete = true
    return try LinkedSearch.validate(graph, keys: keys)
}

extension CheckRequest {
    package func verifyLinkedWitness(on machine: Machine, property: Machine.Property, turns: [RecordedTurn]) throws {
        guard let provider = machine as? any LinkedProvider,
              let position = Array(Machine.Property.allCases).firstIndex(of: property) else { throw LinkedPlanError.replay }
        try provider.verify(turns, property: position)
    }

    package func linkedSearch(initial: [Machine], maximumStates: Int, recovery: Bool = false,
                              storage: (any LinkedReductionStore)? = nil) throws -> LinkedSearch {
        guard let provider = initial.first as? any LinkedProvider else { return try LinkedSearch() }
        let safety = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        let reason: String?
        if recovery {
            reason = "concrete recovery"
        } else if maximumStates != 1_000_000 {
            reason = "concrete state limit"
        } else if usesView || selectedSymmetry != nil || fairnessGroup != nil || globalFreeze != nil ||
                    !Set(expectations.keys).isSubset(of: safety) {
            reason = "selected evidence requires concrete states"
        } else {
            reason = nil
        }
        let selection = Set(Machine.Property.allCases.enumerated().compactMap { expectations[$0.element] == nil ? nil : $0.offset })
        let snapshots = initial.compactMap { $0.snapshot as? SystemSnapshot }
        guard snapshots.count == initial.count else { throw LinkedPlanError.invalid }
        guard let first = snapshots.first else { return try LinkedSearch() }
        return try MemberIDPools.$current.withValue(first.configuration.pools) {
            let nodes = try provider.topology(snapshots, selection: selection, prefix: "", discovering: reason == nil)
            return try LinkedSearch(nodes, reason: reason, limit: min(64, maximumStates), storage: storage)
        }
    }
}
