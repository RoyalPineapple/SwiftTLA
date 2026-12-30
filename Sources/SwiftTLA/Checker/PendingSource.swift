/// The frontier owns only evidence demanded before the source was admitted.
/// A skipped arrival drops its demand with the local entry. The checker removes
/// an admitted entry from the queue before consuming its occurrences.
struct PendingSource<Machine: StateMachine>: Sendable {
    let machine: Machine
    private let binding: _AuthoredEnabledness.Binding?

    static var readsBindings: Bool { LeafSource<Machine>.required || Machine.self is any CollectingOwner.Type }

    init(_ machine: Machine, order: PendingOrder = .declared, observingIdle: Bool = false) {
        self.machine = machine
        if let owner = machine as? any CollectingOwner {
            binding = owner.enablednessBinding(order: order, observingIdle: observingIdle)
        } else if LeafSource<Machine>.required {
            binding = .owned(LeafSource(machine: machine, order: order))
        } else {
            binding = nil
        }
    }

    var hasOwner: Bool { binding != nil }

    var leaf: LeafSource<Machine>? {
        guard case .owned(let owner) = binding else { return nil }
        return owner as? LeafSource<Machine>
    }

    var completedIdle: RowIdle? {
        guard case .owned(let owner) = binding else { return nil }
        return (owner as? any ObservingIdle)?.completedIdle
    }

    var linkedIdle: (any LinkedIdleSource)? {
        guard case .owned(let owner) = binding else { return nil }
        return owner as? any LinkedIdleSource
    }

    func collect<T>(_ body: () throws -> T) rethrows -> T {
        guard let binding else { return try body() }
        return try _AuthoredEnabledness.$current.withValue(binding, operation: body)
    }

    func visit(_ visitor: (MachineOutcome<Machine>) throws -> Bool) throws {
        try collect { try machine.visitOutcomes(for: nil, visitor) }
    }
}

enum PendingOrder: Sendable { case declared, sampled }

private protocol CollectingOwner {
    func enablednessBinding(order: PendingOrder, observingIdle: Bool) -> _AuthoredEnabledness.Binding?
}

protocol CollectedEnabledness: Sendable {
    var order: PendingOrder { get }
}

/// The enclosing answer and the raw owned sites it inspected. A child
/// projects only its own successful turns, even when its sibling moved.
struct LinkedReadiness: Sendable {
    let isIdle: Bool
    var children: [WireStorage.Role: [Int: Bool]] = [:]
}

enum RowIdle: Sendable {
    case owned(_OwnedReadiness)
    case linked(LinkedReadiness)
    // Room may hide a receiver's local turn. Preserve the completed sites
    // and ask only about the missing member if the judge needs this state.
    case incomplete(@Sendable (SystemSnapshot) throws -> LinkedReadiness)
}

private protocol ObservingIdle: CollectedEnabledness {
    var completedIdle: RowIdle? { get }
}

/// A concrete source, never its VIEW representative. The same synchronous
/// binding answers getter demands and resumes the turn producer at expansion.
struct OwnedSource<Spec: SystemSpecification>: ObservingIdle {
    let machine: SystemMachine<Spec>
    let order: PendingOrder
    let observingIdle: Bool
    let turns = OwnedReadinessReuse<Spec>()

    var completedIdle: RowIdle? { observingIdle ? .owned(turns.completed()) : nil }

    static var current: Self? {
        _AuthoredEnabledness.owner as? Self
    }
}

/// Request a result from the source expansion without demanding any turn.
protocol LinkedIdleSource: CollectedEnabledness {
    func requestIdle()
    var observedIdle: Bool? { get }
}

/// An exhaustive idle query has demanded the inside sites, but not the outside
/// inputs. Keep each demanded occurrence with its script until the source expands.
struct LinkedSource<Spec: SystemSpecification>: LinkedIdleSource, ObservingIdle {
    typealias Machine = SystemMachine<Spec>
    let machine: Machine
    let order: PendingOrder
    let demand = Locked((prior: Demand?.none, requested: false, idle: RowIdle?.none, fronts: [Int: Receipt]()))

    /// NoUnacceptedMessage asks only about the receiver. Its successful
    /// occurrence still owes settlement, publication and any later choices.
    struct Receipt: Sendable {
        let recording = _TakenOutputs.recording
        let plan: ReceiverDemand
        let first: SystemBoxEvent?
        let choices: ChoiceScript?
    }

    func observed(_ index: Int) -> Machine.Front? {
        demand.withLock { state in
            if let prior = state.prior, prior.recording == _TakenOutputs.recording {
                return prior.fronts.first { $0.0 == index }?.1
            }
            guard let receipt = state.fronts[index], receipt.recording == _TakenOutputs.recording else { return nil }
            return receipt.first == nil ? .refused : .accepted
        }
    }

    func probe(_ index: Int, on wire: SystemWire<Spec>, from models: SystemModels,
               receiving plan: ReceiverDemand) throws -> Machine.Front {
        let outer = ChoiceScript.current
        var receipt = Receipt(plan: plan, first: nil, choices: nil)
        do {
            try wire.visitReceiver(models, demand: plan) { event in
                switch event {
                case .attempt: return
                case .capacityRejected: throw EndOfRow.stop
                case .step:
                    let choices = ChoiceScript.current
                    receipt = Receipt(plan: plan, first: event, choices: choices === outer ? nil : choices)
                    throw ReceiverDemand.Accepted.front
                }
            }
        } catch EndOfRow.stop {
            // A blocked delivery needs a separate, guard-only acceptance read.
            return .noRoom
        } catch ReceiverDemand.Accepted.front {}
        demand.withLock { [receipt] in $0.fronts[index] = receipt }
        return receipt.first == nil ? .refused : .accepted
    }

    func takeFront(_ index: Int) -> Receipt? {
        demand.withLock { state in
            guard let receipt = state.fronts.removeValue(forKey: index), receipt.recording == _TakenOutputs.recording else {
                return nil
            }
            return receipt
        }
    }

    func requestIdle() { demand.withLock { $0.requested = true } }
    var completedIdle: RowIdle? { demand.withLock { $0.idle } }
    var observedIdle: Bool? {
        if case .linked(let result) = completedIdle { return result.isIdle }
        return nil
    }

    struct Demand: Sendable {
        let recording = _TakenOutputs.recording
        private typealias Entry = (MachineOutcome<Machine>, ChoiceScript.Run?)
        private var entries: [Entry?] = []
        private var sampled: [Spec.Action: [Entry?]]?
        var fronts: [(Int, Machine.Front)] = []
        var idle = LinkedReadiness(isIdle: false)

        init(order: PendingOrder) {
            if order == .sampled { sampled = [:] }
        }

        mutating func record(_ event: MachineOutcome<Machine>) {
            let entry = (event, ChoiceScript.current?.run.withLock { $0 })
            guard sampled != nil else { return entries.append(entry) }
            // A sampled visit requests a shuffled subset of the action roster.
            // Keep each physical occurrence once, in producer order for its action.
            let action: Spec.Action
            switch event {
            case .attempt(let value), .capacityRejected(let value): action = value
            case .step(let step): action = step.action
            }
            sampled?[action, default: []].append(entry)
        }

        func selection(_ action: Spec.Action) -> Self {
            var result = Self(order: .declared)
            result.entries = sampled?[action] ?? []
            return result
        }

        mutating func consume(_ visit: (MachineOutcome<Machine>) throws -> Bool) throws -> Bool {
            let script = ChoiceScript()
            for index in entries.indices {
                guard let (event, run) = entries[index] else { throw SystemMachineError.memberMismatch }
                entries[index] = nil
                if let run { script.run.withLock { $0 = run } }
                let more = try ChoiceScript.$current.withValue(run == nil ? nil : script) { try visit(event) }
                if !more { return false }
            }
            return true
        }
    }

    func take(for action: Spec.Action?) -> (prior: Demand?, requested: Bool) {
        demand.withLock { state in
            if let action {
                guard order == .sampled, let prior = state.prior, prior.recording == _TakenOutputs.recording else {
                    return (nil, false)
                }
                return (prior.selection(action), false)
            }
            guard order == .declared else { return (nil, false) }
            defer { state.prior = nil }
            return (state.prior?.recording == _TakenOutputs.recording ? state.prior : nil, state.requested)
        }
    }
}

extension SystemMachine: CollectingOwner {
    fileprivate func enablednessBinding(order: PendingOrder, observingIdle: Bool) -> _AuthoredEnabledness.Binding? {
        guard snapshot.owned != nil else {
            let source = LinkedSource(machine: self, order: order)
            if observingIdle { source.requestIdle() }
            return .owned(source)
        }
        return .owned(OwnedSource(machine: self, order: order, observingIdle: observingIdle))
    }

    /// An authored guard uses its actual entry value. A standalone call
    /// has no frontier entry and leaves no evidence behind.
    @_documentation(visibility: internal)
    public static func _ownedEnabled(_ action: Action, on model: Spec.Model) throws -> Bool {
        guard let root = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
        let configuration = Spec._refinementConfiguration(of: model)
        if let row = _AuthoredEnabledness.owner as? CompletedRow<Self> {
            guard let observed = row.endpoint(where: { Self(snapshot: $0).configuration == configuration && $0.owner.matches(model) })
            else { throw ExplorationError.configurationMismatch }
            return observed.enabled(action)
        }
        if let source = OwnedSource<Spec>.current, source.machine.configuration == configuration,
           source.machine.snapshot.owner.matches(model) {
            return try source.machine._ownedEnabled(action)
        }
        let machine = Self(owned: root, configuration: SystemConfiguration(value: configuration))
        return try machine._ownedEnabled(action)
    }

    @_documentation(visibility: internal)
    public func _ownedEnabled(_ action: Action) throws -> Bool {
        guard let root = snapshot.owned else { throw SystemMachineError.memberMismatch }
        do {
            return try ChoiceScript.$selected.withValue(nil) {
                try _TakenOutputs.isolating {
                    try hasOwnedBinding(root, selected: action, reuse: collectedTurns)
                }
            }
        } catch let failure as MachineActionEvaluationFailure<Action> {
            throw failure.reason
        }
    }

    var linkedSource: LinkedSource<Spec>? {
        guard let source = _AuthoredEnabledness.owner as? LinkedSource<Spec>, ChoiceScript.selected == nil,
              ChoicePicker.current?.picks != true, _TakenOutputs.observer == nil,
              source.machine.snapshot == snapshot, source.machine.hasSameConfiguration(as: self) else { return nil }
        return source
    }

    var collectedTurns: OwnedReadinessReuse<Spec>? {
        guard let source = OwnedSource<Spec>.current, source.machine.snapshot == snapshot,
              source.machine.hasSameConfiguration(as: self) else { return nil }
        return source.turns
    }

    /// Direct claim reads have the lifetime of that read. A checker already
    /// bound to the receiver keeps its demands through admission.
    func withClaimSource<T>(_ body: () throws -> T) rethrows -> T {
        if snapshot.owned == nil || collectedTurns != nil { return try body() }
        return try PendingSource(self).collect(body)
    }
}
