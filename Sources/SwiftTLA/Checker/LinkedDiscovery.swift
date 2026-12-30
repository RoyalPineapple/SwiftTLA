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
    public let outboxCapacity: Int
    public let operations: [String]?
    public let reduction: LinkedReductionSummary?
    /// Rows this check's refinement examined for this member, including a refinement that ran out. Nil when it
    /// built no classes here.
    public var refinementStates: Int?
}

package struct LinkedSearch: Sendable {
    struct Table: Sendable {
        let ordered: [SystemMemberState]
        let mapping: [Int]
        var classes: Int { Set(mapping).count }
        let evidence: LinkedArchive.Validated?
        struct Witness: Sendable {
            let state: SystemMemberState
            let inputs: Set<FormalActionCall>
        }
        let projection: [SystemMemberState: Witness]

        /// Internal sends are unrestricted by @In. The open graph only proves
        /// equivalence for calls it observed, including explicit refusals. Each
        /// FIFO head must be covered before its source can be merged, even if
        /// delivery itself would leave the receiver in a previously seen state.
        func witness(for state: SystemMemberState, driver: (any PhysicalDriver)?, copy: Int?,
                     readHead: LinkedNode.ReadHead?, leases: LinkedLeases) throws -> SystemMemberState {
            guard let witness = projection[state] else { throw LinkedPlanError.outsideDomain }
            if let queue = driver?.queues.inbox, queue.count > 0 {
                guard let readHead, try witness.inputs.contains(readHead(queue, copy, leases)) else {
                    throw LinkedPlanError.outsideDomain
                }
            }
            return witness.state
        }
    }

    struct Entry: Sendable {
        let path: String
        let index: Int
        let copies: Bool
        let readHead: LinkedNode.ReadHead?
        var children: LinkedSearch
        let table: Table?
    }

    package private(set) var roles: [LinkedCheckScope] = []
    private var entries: [Entry] = []
    var boundaries: [Int: Boundary] = [:]
    // A copy family has no initial receiver. Keep its declared route until the
    // first actual insertion, then use that value for the ordinary local proof.
    private var waiting: [LinkedNode] = []
    private var storage: (any LinkedReductionStore)?
    package private(set) var reduced = false
    private(set) var awaitingCopies = false
    var needsProjection: Bool { reduced || awaitingCopies }
    package enum Discovery {
        case began
        case finished(LinkedSearch)
    }
    package private(set) var discoveryStates = 0
    /// Rows refinement examined in the analyses this search built.
    package private(set) var refinementStates = 0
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
        for original in table.ordered where table.projection[original]?.state == key {
            values += try entry.children.records(original)
            guard values.count <= 512 else { throw LinkedPlanError.incomplete }
        }
        guard !values.isEmpty else { throw LinkedPlanError.outsideDomain }
        return values
    }

    func key(_ snapshot: SystemSnapshot) throws -> SystemSnapshot {
        guard reduced else { return snapshot }
        return try key(snapshot, members: snapshot.members)
    }

    private func key(_ snapshot: SystemSnapshot, members concrete: [SystemMemberState]) throws -> SystemSnapshot {
        var members = concrete
        for entry in entries where entry.table != nil || entry.children.reduced {
            guard members.indices.contains(entry.index) else { throw LinkedPlanError.outsideDomain }
            if entry.copies, let table = entry.table {
                let copies = try members[entry.index].copies.map { copy in
                    let state = try table.witness(for: SystemMemberState(copy.machine), driver: copy.driver, copy: copy.number,
                                                  readHead: entry.readHead, leases: snapshot.leases)
                    guard let witness = state.base else { throw LinkedPlanError.outsideDomain }
                    return SystemMemberCopy(number: copy.number, machine: witness)
                }
                members[entry.index] = SystemMemberState(copies: copies)
                continue
            }
            let child = try entry.children.project(members[entry.index])
            if let table = entry.table {
                members[entry.index] = try table.witness(for: child, driver: concrete[entry.index].driver, copy: nil,
                                                         readHead: entry.readHead, leases: snapshot.leases)
            } else {
                members[entry.index] = child
            }
        }
        var projected = snapshot
        try projected.install(members)
        return projected
    }

    func project(_ state: SystemMemberState) throws -> SystemMemberState {
        guard reduced else { return state }
        guard let provider = state.base as? any LinkedProvider else { throw LinkedPlanError.outsideDomain }
        return try provider.projected(by: self)
    }

    /// Intern closed leaf problems before doing any work. The queue, address and current
    /// position stay at the declaration. A composite still executes its own scheduler.
    /// `limit` is per exploration: a shared discovery together with its members' refinement has one limit, each
    /// composite parent's exploration has its own, and so does the root search.
    init(_ nodes: [LinkedNode] = [], reason: String? = nil, limit: Int = defaultCheckStateLimit, storage: (any LinkedReductionStore)? = nil,
         workers: Int = LinkedPreparation.defaultWorkers, observe: (@Sendable (LinkedPreparation.Event) -> Void)? = nil) throws {
        var groups = LeafGroups()
        if reason == nil { try groups.collect(nodes) }
        let team = LinkedPreparation(workers: workers, observe: observe)
        var leaves: [Analysis] = []
        for start in stride(from: 0, to: groups.batches.count, by: team.workers) {
            let wave = Array(groups.batches[start...].prefix(team.workers))
            leaves += try Analysis.prepare(wave, children: LinkedSearch(), limit: limit, storage: storage, team: team)
        }
        try self.init(nodes, reason: reason, limit: limit, byPath: groups.byPath, leaves: leaves, storage: storage)
    }

    private init(_ nodes: [LinkedNode], reason: String?, limit: Int, byPath: [String: Int], leaves: [Analysis],
                 storage: (any LinkedReductionStore)?) throws {
        for node in nodes {
            try LaneCancellation.check()
            let children = try LinkedSearch(node.children, reason: reason, limit: limit, byPath: byPath, leaves: leaves, storage: storage)
            roles += children.roles
            discoveryStates += children.discoveryStates
            refinementStates += children.refinementStates
            analyses += children.analyses
            var table: Table?
            if let route = node.route {
                let result: Analysis
                if let fallback = reason ?? node.reason {
                    result = Analysis(fallback: fallback)
                } else if node.copies && node.starts.isEmpty {
                    waiting.append(node)
                    self.storage = storage
                    result = Analysis(fallback: "no live copies")
                } else if let id = byPath[node.path] {
                    result = leaves[id]
                } else {
                    result = try Analysis.prepare([node], children: children, limit: limit, storage: storage)[0]
                }
                let origin = result.origin == node.path
                if origin { refinementStates += result.refined ?? 0 }
                let built = origin && result.discovered != nil
                if built {
                    discoveryStates += result.discovered ?? 0
                    analyses += 1
                }
                boundaries[node.index] = Boundary(result.table)
                table = result.fallback == nil ? result.table : nil
                let dependencies = children.roles.filter { $0.fallback == nil }.map(\.name)
                roles.append(.init(name: node.path, states: result.states, edges: result.edges,
                                   classes: result.table?.classes ?? result.states, fallback: result.fallback,
                                   dependencies: dependencies, producers: route.producers, handler: route.handler, capacity: route.capacity,
                                   outboxCapacity: route.outboxCapacity, operations: route.operations?.sorted(),
                                   reduction: result.receipt?.attributed(to: origin),
                                   refinementStates: origin ? result.refined : nil))
            } else if !children.boundaries.isEmpty {
                boundaries[node.index] = .owned(children)
            }
            if table != nil || children.needsProjection {
                entries.append(Entry(path: node.path, index: node.index, copies: node.copies, readHead: node.readHead,
                                     children: children, table: table))
            }
        }
        updateStatus()
    }

    private mutating func updateStatus() {
        reduced = entries.contains { $0.table != nil || $0.children.reduced }
        awaitingCopies = !waiting.isEmpty || entries.contains { $0.children.awaitingCopies }
    }

    /// The caller serializes admissions. A later copy outside the proved
    /// domain must still raise outsideDomain, never extend the quotient.
    mutating func key(_ snapshot: SystemSnapshot, limit: Int, report: ((Discovery) -> Void)?) throws -> SystemSnapshot {
        guard awaitingCopies else { return try key(snapshot) }
        var started = false
        let members = snapshot.members
        try bindCopies(in: members, limit: limit) {
            if !started { started = true; report?(.began) }
        }
        if started { report?(.finished(self)) }
        return try reduced ? key(snapshot, members: members) : snapshot
    }

    private mutating func bindCopies(in members: [SystemMemberState], limit: Int, begin: () -> Void) throws {
        for i in entries.indices where entries[i].children.awaitingCopies {
            let index = entries[i].index
            guard members.indices.contains(index), let child = members[index].base?.snapshot as? SystemSnapshot else {
                throw LinkedPlanError.outsideDomain
            }
            let previous = entries[i].children
            var bound = previous
            var changed = false
            try bound.bindCopies(in: child.members, limit: limit) { changed = true; begin() }
            guard changed else { continue }
            discoveryStates -= previous.discoveryStates
            refinementStates -= previous.refinementStates
            analyses -= previous.analyses
            try replace(previous.roles, with: bound)
            entries[i].children = bound
            if case .owned = boundaries[index] { boundaries[index] = .owned(bound) }
        }
        var remaining: [LinkedNode] = []
        for var node in waiting {
            guard members.indices.contains(node.index) else { throw LinkedPlanError.outsideDomain }
            let copies = members[node.index].copies
            guard !copies.isEmpty else { remaining.append(node); continue }
            begin()
            node.starts = copies.map { SystemMemberState($0.machine) }
            if let nested = node.starts.first?.base as? any LinkedProvider {
                let roots = node.starts.compactMap { $0.base?.snapshot as? SystemSnapshot }
                guard roots.count == copies.count else { throw LinkedPlanError.outsideDomain }
                node.children = try nested.topology(roots, selection: node.selection, prefix: node.path + ".", discovering: true)
            }
            let bound = try LinkedSearch([node], limit: limit, storage: storage, workers: 1)
            guard let role = roles.first(where: { $0.name == node.path }) else { throw LinkedPlanError.invalid }
            try replace([role], with: bound)
            boundaries[node.index] = bound.boundaries[node.index]
            entries += bound.entries
        }
        waiting = remaining
        if waiting.isEmpty { storage = nil }
        updateStatus()
    }

    private mutating func replace(_ prior: [LinkedCheckScope], with result: LinkedSearch) throws {
        guard let first = prior.first, let index = roles.firstIndex(where: { $0.name == first.name }) else {
            throw LinkedPlanError.invalid
        }
        roles.replaceSubrange(index..<(index + prior.count), with: result.roles)
        discoveryStates += result.discoveryStates
        refinementStates += result.refinementStates
        analyses += result.analyses
    }

    static func validate(_ graph: LinkedGraph, keys: [SystemMemberState], children: LinkedSearch,
                         budget: Int) throws -> (table: Table, examined: Int) {
        let relation = try graph.partition(budget: budget)
        do {
            guard relation.defect(in: graph) == nil, keys.count == graph.rows.count else { throw LinkedPlanError.invalid }
            let evidence = try? LinkedArchive(keys: keys.map(children.archiveKey), graph: graph, relation: relation).validated().evidence
            let table = try bind(keys: keys, mapping: relation.mapping, evidence: evidence) { index in
                let row = graph.rows[index]
                return row.observation.refused.union(row.edges.compactMap { edge in
                    guard case .input(let call) = edge.label.move else { return nil }
                    return call
                })
            }
            return (table, relation.examined)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LinkedRefinementFailure(examined: relation.examined, reason: error)
        }
    }

    static func bind(keys: [SystemMemberState], mapping: [Int], evidence: LinkedArchive.Validated?,
                     inputs: (Int) -> Set<FormalActionCall>) throws -> Table {
        guard mapping.count == keys.count else { throw LinkedPlanError.invalid }
        var witnesses: [Int: Table.Witness] = [:]
        var projection: [SystemMemberState: Table.Witness] = [:]
        for (index, state) in keys.enumerated() {
            let block = mapping[index]
            let witness = witnesses[block] ?? Table.Witness(state: state, inputs: inputs(index))
            witnesses[block] = witness
            projection[state] = witness
        }
        guard projection.count == keys.count else { throw LinkedPlanError.invalid }
        return Table(ordered: keys, mapping: mapping, evidence: evidence, projection: projection)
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

    private struct Scope: Hashable {
        let selection: Set<Int>
        let operations: Set<String>?
        let discarded: Set<String>
    }

    private var ids: [Key: Int] = [:]
    private var scopes: [[Scope: Int]] = []
    private var occurrences: [String: (Int, Int)] = [:]
    private(set) var batches: [[LinkedNode]] = []

    var byPath: [String: Int] {
        var offset = 0
        let offsets = batches.map { batch in
            defer { offset += batch.count }
            return offset
        }
        return occurrences.mapValues { offsets[$0.0] + $0.1 }
    }

    mutating func collect(_ nodes: [LinkedNode]) throws {
        for node in nodes {
            try LaneCancellation.check()
            try collect(node.children)
            guard let route = node.route, node.reason == nil, let key = Key(node) else { continue }
            let batch = ids[key] ?? batches.count
            if batch == batches.count {
                ids[key] = batch
                batches.append([])
                scopes.append([:])
            }
            let scope = Scope(selection: node.selection, operations: route.operations, discarded: node.discarded)
            let id = scopes[batch][scope] ?? batches[batch].count
            if id == batches[batch].count {
                scopes[batch][scope] = id
                batches[batch].append(node)
            }
            guard occurrences.updateValue((batch, id), forKey: node.path) == nil else { throw LinkedPlanError.invalid }
        }
    }
}

/// Interactions and property positions are local. Only the enclosing machine assigns a
/// role, copy and caller when it actually executes the transition and records the turn.
/// Saturate declared external calls. Projection checks each actual inbox head against
/// this evidence. Use the first concrete witness of each key for execution.
func discoverMember<M: SystemMemberMachine>(
    _ first: M, node: LinkedNode, children: LinkedSearch, limit: Int, keys: inout [SystemMemberState]
) throws -> LinkedGraph {
    guard !M.hasActionConstraint, M.hasStateConstraintForReport != true,
          M.stateConstraintNames.isEmpty, M.actionConstraintNames.isEmpty, M._systemCopyRoles.isEmpty else { throw LinkedPlanError.unsupported }
    guard limit > 0 else { throw LinkedPlanError.incomplete }
    var collector = try CheckerRun(concreteLimit: limit)
    var states: [SystemMemberState] = [], ids: [SystemMemberState: Int] = [:]
    func admit(_ state: SystemMemberState) throws -> Int {
        let machine = try state.machine(as: M.self)
        guard machine.hasSameConfiguration(as: first) else { throw LinkedPlanError.unsupported }
        let key = try children.project(state)
        let before = states.count
        let id: Int
        do {
            id = try collector.admit(state, key: key, states: &states, index: &ids)
        } catch ExplorationError.stateLimitExceeded {
            throw LinkedPlanError.incomplete
        }
        if id == before { keys.append(key) }
        return id
    }
    var starts = Set<Int>()
    var rows: [LinkedGraph.Row] = []
    var names: [FormalActionCall: M.Action] = [:]
    let end = try CheckerRun.collect(node.starts, ask: { try collector.ask($0) }, initial: { start in
        starts.insert(try admit(start))
        return nil
    }, expand: { source, probe in
        try LaneCancellation.check()
        guard !probe, source == rows.count, states.indices.contains(source) else { throw LinkedPlanError.invalid }
        let state = states[source]
        rows.append(try memberRow(state, node: node, as: M.self, names: &names) { label, next in
            .init(label: label, target: try admit(next))
        })
        return try collector.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
    })
    guard case .finished(.exhausted) = end else { throw LinkedPlanError.incomplete }
    return LinkedGraph(starts: starts, rows: rows, complete: true)
}

/// Binding a stored witness and exploring an open graph use the same typed transitions.
func memberRow<M: SystemMemberMachine>(
    _ state: SystemMemberState, node: LinkedNode, as _: M.Type, names: inout [FormalActionCall: M.Action],
    edge: (LinkedInteraction, SystemMemberState) throws -> LinkedGraph.Edge
) throws -> LinkedGraph.Row {
    let machine = try state.machine(as: M.self)
    let system = machine as? any LinkedProvider
    // A holder streams one declared roster. A leaf takes only the bindings
    // selected by this route, just like a sampled visit to a concrete source.
    let source = PendingSource(machine, order: system == nil ? .sampled : .declared)
    return try source.collect {
        var row = LinkedGraph.Row(observation: try node.observe(state), edges: [])
        func input(_ value: any Sendable) throws -> FormalActionCall? {
            guard let action = value as? M.Action else { throw LinkedPlanError.invalid }
            let call = try M._systemFormalCall(for: action)
            guard node.route?.operations?.contains(call.name) != false else { return nil }
            if let other = names[call], other != action { throw LinkedPlanError.unsupported }
            names[call] = action
            try LaneCancellation.check()
            row.observation.refused.insert(call)
            return call
        }
        func append(_ label: LinkedInteraction, _ next: SystemMemberState) throws {
            try LaneCancellation.check()
            if case .input(let call) = label.move { row.observation.refused.remove(call) }
            row.edges.append(try edge(label, next))
        }
        if let system {
            try system.visitReduction(resuming: source.cursor, allowing: input, append)
        } else {
            guard M._systemInsideStepCount == 0 else { throw LinkedPlanError.unsupported }
            for action in try machine.actionCandidates() {
                guard let call = try input(action) else { continue }
                try source.visit(for: action) { event in
                    guard case .step(let step) = event else { return true }
                    let outcome = try step.memberResult()
                    try append(.init(role: "", copy: nil, move: .input(call), outputs: outcome.requests),
                               SystemMemberState(outcome.member))
                    return true
                }
            }
        }
        return row
    }
}

extension SystemMachine {
    /// Filtering the actual roster keeps the original input ordinal and the
    /// claim's suspended choices. Inside turns consume the remaining demand.
    func visitReduction(resuming cursor: _AuthoredCursor?, allowing input: (any Sendable) throws -> FormalActionCall?,
                        _ yield: (LinkedInteraction, SystemMemberState) throws -> Void) throws {
        var offered: FormalActionCall?
        let pending = try collection(for: cursor)
        try visitBindings(row, selected: nil, room: { true }, qualified: true, includeInput: { action in
            offered = try input(action)
            return offered != nil
        }, reuse: (pending as? OwnedSource<Spec>)?.turns, consuming: true, fronts: pending as? LinkedSource<Spec>) { event in
            guard case .step(let step) = event else { return true }
            let move: LinkedInteraction.Move
            if let number = step.inside {
                move = .inside(number, try formalCall(for: step.action))
            } else if let offered {
                move = .input(offered)
            } else { throw LinkedPlanError.invalid }
            let outcome = try step.memberResult()
            try yield(.init(role: "", copy: nil, move: move, outputs: outcome.requests), SystemMemberState(outcome.member))
            return true
        }
    }
}

/// The state limit `#check` uses when none is given. Linked classes stand in for concrete states only under it.
public let defaultCheckStateLimit = 1_000_000

extension CheckRequest {
    /// Why this check searches concrete states instead of linked classes, or nil when classes may stand in for
    /// them. Discovery and capture both read it here.
    package func concreteReason(maximumStates: Int) -> String? {
        if maximumStates != defaultCheckStateLimit { return "concrete state limit" }
        let safety = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        if usesView || selectedSymmetry != nil || fairnessGroup != nil || globalFreeze != nil
            || !Set(expectations.keys).isSubset(of: safety) {
            return "selected evidence requires concrete states"
        }
        return nil
    }

    /// `property` nil checks that the trace ends in a stop.
    package func verifyLinkedWitness(initial: [Machine], property: Machine.Property?, turns: [RecordedTurn]) throws {
        guard let provider = Machine.self as? any LinkedProvider.Type else { throw LinkedPlanError.replay }
        try provider.verify(initial: initial, property: property, turns: turns)
    }

    package func linkedSearch(initial: [Machine], maximumStates: Int, recovery: Bool = false,
                              storage: (any LinkedReductionStore)? = nil, workers: Int = LinkedPreparation.defaultWorkers,
                              observe: (@Sendable (LinkedPreparation.Event) -> Void)? = nil) throws -> LinkedSearch {
        guard let provider = initial.first as? any LinkedProvider else { return try LinkedSearch() }
        let reason = recovery ? "concrete recovery" : concreteReason(maximumStates: maximumStates)
        let selection = Set(Machine.Property.allCases.enumerated().compactMap { expectations[$0.element] == nil ? nil : $0.offset })
        let snapshots = initial.compactMap { $0.snapshot as? SystemSnapshot }
        guard snapshots.count == initial.count else { throw LinkedPlanError.invalid }
        let nodes = try provider.topology(snapshots, selection: selection, prefix: "", discovering: reason == nil)
        return try LinkedSearch(nodes, reason: reason, limit: maximumStates, storage: storage, workers: workers, observe: observe)
    }
}
