struct LinkedMaterial: Sendable {
    let graph: LinkedGraph
    let keys: [SystemMemberState]
}

/// Optional, bounded evidence collected by the existing exhaustive visitor. A
/// partial traversal or unsupported conversion leaves the ordinary verdict intact.
package final class LinkedCapture<Machine: StateMachine> {
    private let node: LinkedNode
    private let limit = LinkedBudget.states
    private var valid = true
    private var keys: [SystemMemberState] = []
    private var ids: [SystemMemberState: Int] = [:]
    private var rows: [Int: LinkedGraph.Row] = [:]
    private var current: Int?
    private var row: LinkedGraph.Row?
    private var work = 0
    private let reply = ArrivalCheckingRegisters<TransitionEffectObservation?>(nil)
    private let children: LinkedSearch
    private let system: Bool
    private var source: Machine?
    private var actions: [FormalActionCall: Machine.Action] = [:]
    private let systemStep = ArrivalCheckingRegisters<(Int?, [TransitionEffectObservation])?>(nil)
    private let input: (Machine.Action) throws -> FormalActionCall?
    private let hasReply: (Machine.Action) throws -> Bool
    private let names: Set<String>

    package var recordReply: @Sendable (TransitionEffectObservation?) -> Void {
        { [reply] in reply.record($0) }
    }

    package var recordSystemStep: (@Sendable (Int?, [TransitionEffectObservation]) -> Void)? {
        guard system else { return nil }
        return { [systemStep] in systemStep.record(($0, $1)) }
    }

    /// Why a check records no classes for a parent to reuse. A nil reason: the model has nothing a parent calls.
    private struct Refusal: Error {
        let reason: String?
    }

    private init<M: SystemMemberMachine>(_ first: M, initial: [Machine], selection: Set<Int>, plan: LinkedSearch) throws {
        system = first is any LinkedProvider
        children = plan
        names = Set(M._inputNames.values)
        guard system || !names.isEmpty else { throw Refusal(reason: nil) }
        guard system || (!M.hasProcess && M._systemInsideStepCount == 0) else { throw Refusal(reason: "the model has a process") }
        guard M._systemCopyRoles.isEmpty else { throw Refusal(reason: "the model has dictionary members") }
        guard M._compiledSwiftDigest != nil, try first._reductionConfiguration() != nil else {
            throw Refusal(reason: "the model's code has no recorded identity")
        }
        guard !M.hasActionConstraint, M.hasStateConstraintForReport != true, M.stateConstraintNames.isEmpty,
              M.actionConstraintNames.isEmpty else { throw Refusal(reason: "the model has constraints") }
        guard !M._recordsArrivalCheckingRegisters else { throw Refusal(reason: "the model records arrival checks") }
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
        node = LinkedNode(path: "", index: 0, starts: starts, route: route, copies: false,
                          selection: selection, children: [], reason: nil) { state, positions in
            let machine = try state.machine(as: M.self)
            let properties = Array(M.Property.allCases)
            let checks = Set(positions.map { properties[$0] })
            return LinkedObservation(refused: [],
                failed: Set(try machine.violatedInvariants(checking: checks, atLevel: 1).compactMap { properties.firstIndex(of: $0) }),
                reached: Set(try machine.matchedReachabilityProperties(checking: checks).compactMap { properties.firstIndex(of: $0) }),
                idle: try machine.isIdle, unfinished: try machine._hasUnfinishedProcess,
                queues: (machine.snapshot as? SystemSnapshot)?.queues ?? [])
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
            return .capture(try LinkedCapture(first, initial: initial, selection: selection, plan: plan))
        } catch let refusal as Refusal {
            return .unavailable(refusal.reason)
        } catch {
            return .unavailable("its starting states could not be recorded")
        }
    }

    private func admit(_ state: SystemMemberState) throws -> Int {
        let key = try children.project(state)
        if let id = ids[key] { return id }
        guard keys.count < limit else { throw LinkedPlanError.incomplete }
        let id = keys.count
        ids[key] = id
        keys.append(key)
        return id
    }

    func begin(_ machine: Machine) {
        guard valid else { return }
        do {
            guard let member = machine as? any SystemMemberMachine else { throw LinkedPlanError.invalid }
            let step = try member._systemStep()
            let state = SystemMemberState(step.member)
            current = try admit(state)
            var observation = try node.observe(state)
            if !step.requests.isEmpty, try node.observe(SystemMemberState(member)) != observation {
                throw LinkedPlanError.unsupported
            }
            let candidates = try machine.actionCandidates()
            guard candidates.count <= LinkedBudget.work(limit) - work else { throw LinkedPlanError.incomplete }
            for candidate in candidates {
                guard let call = try input(candidate) else { continue }
                if let prior = actions[call], prior != candidate { throw LinkedPlanError.invalid }
                guard names.contains(call.name) else { throw LinkedPlanError.invalid }
                actions[call] = candidate
                observation.refused.insert(call)
            }
            source = machine
            row = .init(observation: observation, edges: [])
            work += candidates.count
        } catch { valid = false }
    }

    func record(_ action: Machine.Action, _ successor: Machine) {
        guard valid else { return }
        do {
            work += 1
            guard work <= LinkedBudget.work(limit), let member = successor as? any SystemMemberMachine else { throw LinkedPlanError.incomplete }
            let step = try member._systemStep()
            let move: LinkedInteraction.Move
            var outputs = step.requests
            if system {
                guard let (number, batch) = systemStep.current, let source else { throw LinkedPlanError.invalid }
                systemStep.record(nil)
                outputs = batch
                if let number {
                    move = .inside(number, try source.formalCall(for: action))
                } else {
                    move = try accepted(action)
                }
            } else {
                move = try accepted(action)
                let result = reply.current
                reply.record(nil)
                guard try hasReply(action) == (result != nil) else { throw LinkedPlanError.invalid }
                if let result { outputs.append(result) }
            }
            let target = try admit(SystemMemberState(step.member))
            row?.edges.append(.init(label: .init(role: "", copy: nil, move: move, outputs: outputs), target: target))
        } catch { valid = false }
    }

    private func accepted(_ action: Machine.Action) throws -> LinkedInteraction.Move {
        guard let call = try input(action), actions[call] == action else { throw LinkedPlanError.invalid }
        row?.observation.refused.remove(call)
        return .input(call)
    }

    func end() {
        guard valid, let current, let row else { return }
        if let prior = rows[current], prior.observation != row.observation || Set(prior.edges) != Set(row.edges) {
            valid = false
        }
        rows[current] = row
        source = nil
        self.row = nil
        self.current = nil
    }

    package func publish(storage: any LinkedReductionStore) throws -> LinkedReductionSummary? {
        guard valid, work <= LinkedBudget.work(limit), current == nil, keys.count == rows.count else { return nil }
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
