struct LinkedMaterial: Sendable {
    let graph: LinkedGraph
    let keys: [SystemMemberState]
}

/// Optional, bounded evidence collected by the existing exhaustive visitor. A
/// partial traversal or unsupported conversion leaves the ordinary verdict intact.
package final class LinkedCapture<Machine: StateMachine> {
    private let node: LinkedNode
    private let limit: Int
    private var valid = true
    private var keys: [SystemMemberState] = []
    private var ids: [SystemMemberState: Int] = [:]
    private var rows: [Int: LinkedGraph.Row] = [:]
    private var current: Int?
    private var row: LinkedGraph.Row?
    private let children: LinkedSearch
    private let system: Bool
    private var source: Machine?
    private var actions: [FormalActionCall: Machine.Action] = [:]
    private var attempted: Set<Machine.Action> = []
    private let properties = Array(Machine.Property.allCases)
    private var claims: [Int: (failed: Set<Int>, reached: Set<Int>)] = [:]
    private let input: (Machine.Action) throws -> FormalActionCall?
    private let hasReply: (Machine.Action) throws -> Bool
    private let names: Set<String>

    private func invalidate() {
        valid = false
        keys.removeAll()
        ids.removeAll()
        rows.removeAll()
        current = nil
        row = nil
        source = nil
        actions.removeAll()
        attempted.removeAll()
        claims.removeAll()
    }

    /// Why a check records no classes for a parent to reuse. A nil reason: the model has nothing a parent calls.
    private struct Refusal: Error {
        let reason: String?
    }

    private init<M: SystemMemberMachine>(_ first: M, initial: [Machine], selection: Set<Int>, plan: LinkedSearch, limit: Int) throws {
        self.limit = limit
        system = first is any LinkedProvider
        children = plan
        names = Set(M._inputNames.values)
        guard system || !names.isEmpty else { throw Refusal(reason: nil) }
        guard system || !M.hasProcess else { throw Refusal(reason: "the model has a process") }
        guard !M.readsCheckingLevel else { throw Refusal(reason: "the model reads the checking level") }
        guard M._systemCopyRoles.isEmpty else { throw Refusal(reason: "the model has dictionary members") }
        guard M._compiledSwiftDigest != nil, try first._reductionConfiguration() != nil else {
            throw Refusal(reason: "the model's code has no recorded identity")
        }
        guard !M.hasActionConstraint, M.hasStateConstraintForReport != true, M.stateConstraintNames.isEmpty,
              M.actionConstraintNames.isEmpty else { throw Refusal(reason: "the model has constraints") }
        _ = try plan.dependencies()
        input = { [system] action in
            guard let action = action as? M.Action else { throw LinkedPlanError.invalid }
            do { return try M._systemFormalCall(for: action) } catch LinkedDoorError.cannotSend where system { return nil }
        }
        hasReply = { action in
            guard let action = action as? M.Action else { throw LinkedPlanError.invalid }
            return M._hasReply(action)
        }
        let starts = try initial.map { machine -> SystemMemberState in
            guard let typed = machine as? M, typed.hasSameConfiguration(as: first) else { throw LinkedPlanError.invalid }
            return SystemMemberState(typed)
        }
        let route = SystemLink(role: "", producers: [], receives: true, handler: nil, dropped: [], capacity: 1, operations: names)
        node = LinkedNode(path: "", index: 0, starts: starts, route: route, copies: false, bounds: [:],
                          selection: selection, children: [], reason: nil) { state, positions in
            let machine = try state.machine(as: M.self)
            let properties = Array(M.Property.allCases)
            let checks = Set(positions.map { properties[$0] })
            return LinkedObservation(refused: [],
                failed: Set(try machine.violatedInvariants(checking: checks, atLevel: 1).compactMap { properties.firstIndex(of: $0) }),
                reached: Set(try machine.matchedReachabilityProperties(checking: checks).compactMap { properties.firstIndex(of: $0) }),
                idle: try machine.isIdle, unfinished: try machine._hasUnfinishedProcess,
                queues: (machine.snapshot as? SystemSnapshot)?.queues.map(\.pending) ?? [])
        }
        for state in starts { _ = try admit(state) }
    }

    package enum Preparation {
        case capture(LinkedCapture)
        /// Why this check records no classes, or nil when the model has nothing to reduce.
        case unavailable(String?)
    }

    package static func prepare(_ request: CheckRequest<Machine>, initial: [Machine], maximumStates: Int,
                                plan: LinkedSearch) -> Preparation {
        if let reason = request.concreteReason(maximumStates: maximumStates) {
            return .unavailable(maximumStates == defaultCheckStateLimit ? reason : "a state limit was given")
        }
        guard request.enumeratesAllInitialStates else { return .unavailable("the check samples its starting states") }
        guard let first = initial.first as? any SystemMemberMachine else { return .unavailable(nil) }
        let selection = Set(Machine.Property.allCases.enumerated().compactMap { request.expectations[$0.element] == nil ? nil : $0.offset })
        do {
            return .capture(try LinkedCapture(first, initial: initial, selection: selection, plan: plan, limit: maximumStates))
        } catch let refusal as Refusal {
            return .unavailable(refusal.reason)
        } catch {
            return .unavailable("its starting states could not be recorded")
        }
    }

    private func admit(_ state: SystemMemberState) throws -> Int {
        let key = try children.project(state)
        if let id = ids[key] { return id }
        let id = keys.count
        ids[key] = id
        keys.append(key)
        return id
    }

    /// Only positive answers need storage until expansion. The positions
    /// are declaration positions, not offsets in the selected claim lists.
    func admitted(_ id: Int, invariants: [Machine.Property], broken: [Bool]?,
                  goals: [Machine.Property], found: [Bool]?) {
        guard valid else { return }
        guard let broken, let found, invariants.count == broken.count, goals.count == found.count else {
            invalidate()
            return
        }
        guard broken.contains(true) || found.contains(true) else { return }
        func positions(_ names: [Machine.Property], _ answers: [Bool]) -> Set<Int> {
            Set(names.indices.compactMap { answers[$0] ? properties.firstIndex(of: names[$0]) : nil })
        }
        claims[id] = (positions(invariants, broken), positions(goals, found))
    }

    func begin(_ pending: PendingSource<Machine>, at id: Int) {
        let machine = pending.machine
        guard valid else { return }
        do {
            guard let member = machine as? any SystemMemberMachine else { throw LinkedPlanError.invalid }
            let step = try member._systemStep()
            let state = SystemMemberState(step.member)
            current = try admit(state)
            let answers = claims.removeValue(forKey: id)
            let observation = LinkedObservation(refused: [], failed: answers?.failed ?? [], reached: answers?.reached ?? [],
                idle: true, unfinished: try member._hasUnfinishedProcess,
                queues: (machine.snapshot as? SystemSnapshot)?.queues.map(\.pending) ?? [])
            // Clearing pending effects changes the state. Only that distinct
            // value needs a separate comparison with the admitted facts.
            if !step.requests.isEmpty, try node.observe(state) != observation {
                throw LinkedPlanError.unsupported
            }
            pending.linkedIdle?.requestIdle()
            source = machine
            row = .init(observation: observation, edges: [])
        } catch { invalidate() }
    }

    /// Count a binding once even when later choices are refused. Room may
    /// reject it before the first physical attempt reaches the operation.
    func offered(_ action: Machine.Action) {
        guard valid, row != nil, attempted.insert(action).inserted else { return }
        do {
            guard let call = try input(action) else { return }
            if let prior = actions[call], prior != action { throw LinkedPlanError.invalid }
            guard names.contains(call.name) else { throw LinkedPlanError.invalid }
            actions[call] = action
            row?.observation.refused.insert(call)
        } catch { invalidate() }
    }

    func record(_ occurrence: MachineStep<Machine>) {
        let action = occurrence.action
        let successor = occurrence.successor
        guard valid else { return }
        do {
            guard let member = successor as? any SystemMemberMachine else { throw LinkedPlanError.incomplete }
            let step = try member._systemStep()
            let move: LinkedInteraction.Move
            var outputs = occurrence.outputs
            if system {
                guard let source else { throw LinkedPlanError.invalid }
                if let number = occurrence.inside {
                    row?.observation.idle = false
                    move = .inside(number, try source.formalCall(for: action))
                } else {
                    move = try accepted(action)
                }
            } else {
                move = try accepted(action)
                let result = occurrence.reply
                guard try hasReply(action) == (result != nil) else { throw LinkedPlanError.invalid }
                if let result { outputs.append(result) }
            }
            let target = try admit(SystemMemberState(step.member))
            row?.edges.append(.init(label: .init(role: "", copy: nil, move: move, outputs: outputs), target: target))
        } catch { invalidate() }
    }

    private func accepted(_ action: Machine.Action) throws -> LinkedInteraction.Move {
        guard attempted.contains(action), let call = try input(action), actions[call] == action else {
            throw LinkedPlanError.invalid
        }
        row?.observation.refused.remove(call)
        return .input(call)
    }

    func end(_ pending: PendingSource<Machine>) {
        guard valid, let current, var row else { return }
        if let source = pending.linkedIdle {
            guard let idle = source.observedIdle else {
                invalidate()
                return
            }
            row.observation.idle = idle
        }
        if let prior = rows[current], prior.observation != row.observation || Set(prior.edges) != Set(row.edges) {
            invalidate()
            return
        }
        rows[current] = row
        attempted.removeAll(keepingCapacity: true)
        source = nil
        self.row = nil
        self.current = nil
    }

    package func publish(storage: any LinkedReductionStore) throws -> LinkedReductionSummary? {
        try Task.checkCancellation()
        guard valid, current == nil, keys.count == rows.count else { return nil }
        // Published or given up, the recorded graph is not needed again.
        defer { invalidate() }
        let starts = try node.starts.map { state -> Int in
            guard let id = ids[try children.project(state)] else { throw LinkedPlanError.invalid }
            return id
        }
        let graph = LinkedGraph(starts: Set(starts), rows: keys.indices.compactMap { rows[$0] }, complete: true)
        let result = try LinkedSearch.Analysis.prepare([node], children: children, limit: limit,
                                                       storage: storage, captured: .init(graph: graph, keys: keys))[0]
        guard result.table != nil, let receipt = result.receipt, receipt.handle != nil else { return nil }
        return receipt
    }
}
