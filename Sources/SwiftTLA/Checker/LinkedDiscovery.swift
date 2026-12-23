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
        let projection: [SystemMemberState: SystemMemberState]
        /// Some state takes a silent step inside its class: only the class's witness shows all its steps.
        let hidesSteps: Bool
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
    var boundaries: [Int: Boundary] = [:]
    package var reduced: Bool { !entries.isEmpty }
    /// Whether some member's class leaves out a silent step, so that a search must take each state's steps from the
    /// state its key stands for, the witnesses of its members' classes, and not from the state it reached.
    package var hidesSteps: Bool {
        entries.contains { $0.table?.hidesSteps == true || $0.children.hidesSteps }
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
                                   operations: route.operations?.sorted(),
                                   reduction: result.receipt?.attributed(to: origin),
                                   refinementStates: origin ? result.refined : nil))
            } else if !children.boundaries.isEmpty {
                boundaries[node.index] = .owned(children)
            }
            if table != nil || children.reduced {
                entries.append(Entry(path: node.path, index: node.index, copies: node.copies, children: children, table: table))
            }
        }
    }

    static func validate(_ graph: LinkedGraph, keys: [SystemMemberState], children: LinkedSearch,
                         budget: Int) throws -> (table: Table, examined: Int) {
        let relation = try graph.partition(budget: budget)
        do {
            guard relation.defect(in: graph) == nil, keys.count == graph.rows.count else { throw LinkedPlanError.invalid }
            let evidence = try? LinkedArchive(keys: keys.map(children.archiveKey), graph: graph, relation: relation).validated()
            return (try bind(keys: keys, mapping: relation.mapping, witnesses: (relation.witnesses, relation.hidesSteps),
                             evidence: evidence), relation.examined)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LinkedRefinementFailure(examined: relation.examined, reason: error)
        }
    }

    /// Each state stands for its class's witness, the state of `witnesses` for its class.
    static func bind(keys: [SystemMemberState], mapping: [Int], witnesses chosen: (witnesses: [Int], hidesSteps: Bool),
                     evidence: LinkedArchive.Validated?) throws -> Table {
        let witnesses = chosen.witnesses
        guard mapping.count == keys.count, witnesses.allSatisfy(keys.indices.contains),
              mapping.allSatisfy(witnesses.indices.contains) else { throw LinkedPlanError.invalid }
        var projection: [SystemMemberState: SystemMemberState] = [:]
        for (state, block) in zip(keys, mapping) {
            projection[state] = keys[witnesses[block]]
        }
        guard projection.count == keys.count else { throw LinkedPlanError.invalid }
        return Table(ordered: keys, mapping: mapping, evidence: evidence, projection: projection, hidesSteps: chosen.hidesSteps)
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
/// Saturate the same typed domain the inbox checks on delivery. Use the first concrete
/// witness of each child-projected key for execution, including the real scheduler.
func discoverMember<M: SystemMemberMachine>(
    _ first: M, node: LinkedNode, children: LinkedSearch, limit: Int, keys: inout [SystemMemberState]
) throws -> LinkedGraph {
    guard !M.hasActionConstraint, M.hasStateConstraintForReport != true, !M._recordsArrivalCheckingRegisters,
          M.stateConstraintNames.isEmpty, M.actionConstraintNames.isEmpty, M._systemCopyRoles.isEmpty else { throw LinkedPlanError.unsupported }
    var states: [SystemMemberState] = [], ids: [SystemMemberState: Int] = [:]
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
    let starts = try Set(node.starts.map(admit))
    var rows: [LinkedGraph.Row] = []
    var names: [FormalActionCall: M.Action] = [:]
    while rows.count < states.count {
        try LaneCancellation.check()
        let state = states[rows.count]
        let machine = try state.machine(as: M.self)
        var row = LinkedGraph.Row(observation: try node.observe(state), edges: [])
        var edges = [LinkedGraph.Edge]()
        try visitMember(machine, input: { node.route?.operations?.contains($0.name) ?? true }, inside: { _ in true },
                        names: &names, refused: &row.observation.refused) { label, next in
            edges.append(.init(label: label, target: try admit(next)))
        }
        row.edges = edges
        rows.append(row)
    }
    return LinkedGraph(starts: starts, rows: rows, complete: true)
}

/// Binding a stored witness and exploring an open graph use the same typed transitions.
func visitMember<M: SystemMemberMachine>(
    _ machine: M, input: (FormalActionCall) -> Bool, inside: (Int) -> Bool,
    names: inout [FormalActionCall: M.Action], refused: inout Set<FormalActionCall>,
    visit: (LinkedInteraction, SystemMemberState) throws -> Void
) throws {
    for action in try machine.actionCandidates() {
        let call: FormalActionCall
        do { call = try M._systemFormalCall(for: action) } catch LinkedDoorError.cannotSend where machine is any LinkedProvider {
            // Scheduled deliveries are not external inputs. Enumerate them below.
            continue
        } catch GeneratedMachineError.noMatchingSuccessor where M.hasProcess {
            // A turn of the model's process is not an input either. It is an inside step, enumerated below.
            continue
        }
        guard input(call) else { continue }
        if let other = names[call], other != action { throw LinkedPlanError.unsupported }
        names[call] = action
        try LaneCancellation.check()
        let outcomes = try machine._systemSteps(for: action)
        if outcomes.isEmpty { refused.insert(call) }
        for outcome in outcomes {
            try LaneCancellation.check()
            let label = LinkedInteraction(role: "", copy: nil, move: .input(call), outputs: outcome.requests)
            try visit(label, SystemMemberState(outcome.member))
        }
    }
    for number in 1..<(M._systemInsideStepCount + 1) where inside(number) {
        try LaneCancellation.check()
        let outcomes = try machine._systemInsideSteps(number)
        for outcome in outcomes {
            try LaneCancellation.check()
            let call = try machine.formalCall(for: outcome.action)
            let label = LinkedInteraction(role: "", copy: nil, move: .inside(number, call), outputs: outcome.requests)
            try visit(label, SystemMemberState(outcome.member))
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

    /// A run of the model itself along `path`, a path between linked classes. Each step of the path is taken from a
    /// state of its class, which may first need steps of its own that the class leaves out: a member's step that
    /// sends nothing and changes nothing its parent sees. Those steps are found by a breadth-first search that keeps
    /// the class, so the run is the shortest such run. A path that ends in a stop also takes such steps until the run
    /// stops. Nil when no such run is found: replay then decides, as for any other trace.
    package func concreteLinkedPath(_ path: [(action: Machine.Action?, state: Machine.Snapshot)], initial: [Machine],
                                    plan: LinkedSearch, endsInStop: Bool,
                                    limit: Int = defaultCheckStateLimit) throws -> [(action: Machine.Action?, state: Machine.Snapshot)]? {
        do {
            return try linkedRun(path, initial: initial, plan: plan, endsInStop: endsInStop, limit: limit)
        } catch is LinkedPlanError {
            return nil
        }
    }

    private func linkedRun(_ path: [(action: Machine.Action?, state: Machine.Snapshot)], initial: [Machine],
                           plan: LinkedSearch, endsInStop: Bool,
                           limit: Int) throws -> [(action: Machine.Action?, state: Machine.Snapshot)] {
        func key(_ machine: Machine) throws -> SystemSnapshot {
            guard let snapshot = machine.snapshot as? SystemSnapshot else { throw LinkedPlanError.replay }
            return try plan.key(snapshot)
        }
        func target(_ snapshot: Machine.Snapshot) throws -> SystemSnapshot {
            guard let snapshot = snapshot as? SystemSnapshot else { throw LinkedPlanError.replay }
            return snapshot
        }
        /// The shortest run from `origin` through states of its class to a state `goal` accepts, with the step
        /// `goal` gives, if any.
        func search(from origin: Machine, goal: (Machine) throws -> (found: Bool, step: (Machine.Action, Machine)?))
            throws -> [(Machine.Action, Machine)] {
            let home = try key(origin)
            var nodes: [(machine: Machine, parent: Int?, action: Machine.Action?)] = [(origin, nil, nil)]
            var seen: Set<Machine.Snapshot> = [origin.snapshot]
            var next = 0
            while next < nodes.count {
                try LaneCancellation.check()
                let node = nodes[next]
                let answer = try goal(node.machine)
                if answer.found {
                    var steps: [(Machine.Action, Machine)] = answer.step.map { [$0] } ?? []
                    var index: Int? = next
                    while let current = index, let action = nodes[current].action {
                        steps.insert((action, nodes[current].machine), at: 0)
                        index = nodes[current].parent
                    }
                    return steps
                }
                for successor in try node.machine.successors() where try key(successor.machine) == home {
                    guard seen.insert(successor.machine.snapshot).inserted else { continue }
                    guard nodes.count < limit else { throw LinkedPlanError.replay }
                    nodes.append((successor.machine, next, successor.action))
                }
                next += 1
            }
            throw LinkedPlanError.replay
        }
        guard let first = path.first, let start = try initial.first(where: { try key($0) == target(first.state) }) else {
            throw LinkedPlanError.replay
        }
        var current = start
        var run: [(action: Machine.Action?, state: Machine.Snapshot)] = [(nil, start.snapshot)]
        for entry in path.dropFirst() {
            guard let action = entry.action else { throw LinkedPlanError.replay }
            let goal = try target(entry.state)
            let steps = try search(from: current) { machine in
                let step = try machine.successors().first { try $0.action == action && key($0.machine) == goal }
                return (step != nil, step.map { ($0.action, $0.machine) })
            }
            run += steps.map { (action: $0.0, state: $0.1.snapshot) }
            current = steps.last?.1 ?? current
        }
        if endsInStop {
            let steps = try search(from: current) { machine in
                (try machine._isStopped(hasSuccessor: !machine.successors().isEmpty), nil)
            }
            run += steps.map { (action: $0.0, state: $0.1.snapshot) }
        }
        return run
    }

    /// `property` nil checks that the trace ends in a stop.
    package func verifyLinkedWitness(on machine: Machine, property: Machine.Property?, turns: [RecordedTurn]) throws {
        guard let provider = machine as? any LinkedProvider else { throw LinkedPlanError.replay }
        guard let property else { return try provider.verify(turns, property: nil) }
        guard let position = Array(Machine.Property.allCases).firstIndex(of: property) else { throw LinkedPlanError.replay }
        try provider.verify(turns, property: position)
    }

    package func linkedSearch(initial: [Machine], maximumStates: Int, recovery: Bool = false,
                              storage: (any LinkedReductionStore)? = nil, workers: Int = LinkedPreparation.defaultWorkers,
                              observe: (@Sendable (LinkedPreparation.Event) -> Void)? = nil) throws -> LinkedSearch {
        guard let provider = initial.first as? any LinkedProvider else { return try LinkedSearch() }
        let reason = recovery ? "concrete recovery" : concreteReason(maximumStates: maximumStates)
        let selection = Set(Machine.Property.allCases.enumerated().compactMap { expectations[$0.element] == nil ? nil : $0.offset })
        let snapshots = initial.compactMap { $0.snapshot as? SystemSnapshot }
        guard snapshots.count == initial.count else { throw LinkedPlanError.invalid }
        guard let first = snapshots.first else { return try LinkedSearch() }
        return try MemberIDPools.$current.withValue(first.configuration.pools) {
            let nodes = try provider.topology(snapshots, selection: selection, prefix: "", discovering: reason == nil)
            return try LinkedSearch(nodes, reason: reason, limit: maximumStates, storage: storage, workers: workers, observe: observe)
        }
    }
}
