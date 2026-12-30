/// The frontier owns only evidence demanded before the source was admitted.
/// A skipped arrival drops its demand with the local entry. The checker removes
/// an admitted entry from the queue before consuming its occurrences.
struct PendingSource<Machine: StateMachine>: Sendable {
    let machine: Machine
    private let binding: _AuthoredEnabledness.Binding?

    static var readsBindings: Bool { LeafSource<Machine>.required || Machine.self is any CollectingOwner.Type }

    init(_ machine: Machine, order: PendingOrder = .declared, observingIdle: Bool = false,
         enclosing: OwnedProcess<Machine.Action>? = nil, multipleMatches: Locked<Bool>? = nil) {
        self.machine = machine
        if let owner = machine as? any CollectingOwner<Machine.Action> {
            binding = owner.enablednessBinding(order: order, observingIdle: observingIdle,
                                               enclosing: enclosing, multipleMatches: multipleMatches)
        } else if LeafSource<Machine>.required || multipleMatches != nil {
            binding = .owned(LeafSource(machine: machine, order: order, enclosing: enclosing, multipleMatches: multipleMatches))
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

    /// Retain the suspended source only for this synchronous arrival review.
    func collect<T>(from source: Self?, _ body: () throws -> T) rethrows -> T {
        guard case .owned(let before) = source?.binding, case .owned(let after) = binding else { return try collect(body) }
        return try _AuthoredEnabledness.$current.withValue(.move(before, after), operation: body)
    }

    /// Only the producer for this entry can consume its saved attempts.
    var cursor: _AuthoredCursor? {
        guard case .owned(let owner) = binding else { return nil }
        return _AuthoredCursor(collecting: owner)
    }

    func visit(for action: Machine.Action? = nil, _ visitor: (MachineOutcome<Machine>) throws -> Bool) throws {
        try machine.visitOutcomes(for: action, resuming: cursor, visitor)
    }
}

// A bound member sees a selected action even when its owner consumes the whole row.
@usableFromInline enum PendingOrder: Sendable { case declared, sampled, member }

fileprivate protocol PendingMember: Sendable {
    associatedtype Machine: StateMachine
    var machine: Machine { get }
}

extension PendingSource: PendingMember {}

private protocol CollectingOwner<Action>: StateMachine {
    func enablednessBinding(order: PendingOrder, observingIdle: Bool, enclosing: OwnedProcess<Action>?,
                            multipleMatches: Locked<Bool>?) -> _AuthoredEnabledness.Binding?
}

@usableFromInline protocol CollectedEnabledness: Sendable {
    var order: PendingOrder { get }
}

/// The receiver runs its typed operation. A checker can also lend it observations
/// from the current row or from the suspended row that produced an arrival.
enum _AuthoredEnabledness {
    enum Binding: Sendable {
        case owned(any CollectedEnabledness)
        case move(any CollectedEnabledness, any CollectedEnabledness)

        var owner: any CollectedEnabledness {
            switch self {
            case .owned(let value), .move(_, let value): value
            }
        }

        func matching<T: CollectedEnabledness>(_ type: T.Type, where matches: (T) -> Bool) -> T? {
            if let value = owner as? T, matches(value) { return value }
            if case .move(let prior, _) = self, let value = prior as? T, matches(value) { return value }
            return nil
        }
    }

    @TaskLocal static var current: Binding?

    static var owner: (any CollectedEnabledness)? { current?.owner }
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
    var turns = OwnedReadinessReuse<Spec>()
    var enclosing: OwnedProcess<Spec.Action>?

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
    var multipleMatches: Locked<Bool>?

    /// A receiver may be suspended after a successful or refused attempt.
    /// Its script must not retain this source through the saved front.
    var choiceAttempt: _AuthoredCursor? {
        multipleMatches.map { _AuthoredCursor(script: ChoiceScript(multipleMatches: $0)) }
    }

    let demand = Locked((prior: Demand?.none, requested: false, idle: RowIdle?.none, fronts: [Int: Receipt]()))

    // A child's local snapshot can equal a sibling's. Share only at its physical
    // role and copy ID in this concrete source, including for nested systems.
    fileprivate let members = Locked<[WireStorage.Role: any PendingMember]>([:])

    func member<Child: SystemMemberMachine>(
        _ child: Child, box: Int, copy: Int?
    ) throws -> PendingSource<Child>? {
        guard PendingSource<Child>.readsBindings || multipleMatches != nil else { return nil }
        let role = WireStorage.Role(index: box, copy: copy)
        let pending = try members.withLock { children -> PendingSource<Child> in
            if let stored = children[role] {
                guard let pending = stored as? PendingSource<Child> else { throw SystemMachineError.memberMismatch }
                return pending
            }
            let pending = PendingSource(child, order: .member, multipleMatches: multipleMatches)
            children[role] = pending
            return pending
        }
        guard pending.machine.snapshot == child.snapshot, pending.machine.hasSameConfiguration(as: child) else {
            return nil
        }
        return pending
    }

    /// A receiver can accept a message even when delivery lacks room.
    /// Keep the claim answer separate from the event owed to the row.
    struct Receipt: Sendable {
        let plan: ReceiverDemand
        let accepted: Bool
        let first: SystemBoxEvent?
    }

    typealias Observation = (fronts: [(Int, Machine.Front)], idle: LinkedReadiness)

    var observation: Observation? {
        demand.withLock { state in
            guard let prior = state.prior else { return nil }
            return (prior.fronts, prior.idle)
        }
    }

    func observed(_ index: Int) -> Machine.Front? {
        demand.withLock { state in
            if let prior = state.prior {
                return prior.fronts.first { $0.0 == index }?.1
            }
            guard let receipt = state.fronts[index] else { return nil }
            return receipt.accepted ? .accepted : .refused
        }
    }

    func probe(_ index: Int, on wire: SystemWire<Spec>, from models: SystemModels,
               receiving plan: ReceiverDemand, accepts: () throws -> Bool) throws -> Machine.Front {
        var first: SystemBoxEvent?
        do {
            try wire.visitReceiver(models, demand: plan, resuming: choiceAttempt) { event in
                if case .attempt = event { return }
                first = event
                throw EndOfRow.stop
            }
        } catch EndOfRow.stop {}
        let accepted: Bool
        if case .capacityRejected? = first {
            accepted = try accepts()
        } else {
            accepted = first != nil
        }
        let receipt = Receipt(plan: plan, accepted: accepted, first: first)
        demand.withLock { $0.fronts[index] = receipt }
        return accepted ? .accepted : .refused
    }

    func takeFront(_ index: Int) -> Receipt? {
        demand.withLock { $0.fronts.removeValue(forKey: index) }
    }

    func requestIdle() { demand.withLock { $0.requested = true } }
    var completedIdle: RowIdle? { demand.withLock { $0.idle } }
    var observedIdle: Bool? {
        if case .linked(let result) = completedIdle { return result.isIdle }
        return nil
    }

    struct Demand: Sendable {
        var fronts: [(Int, Machine.Front)] = []
        var idle = LinkedReadiness(isIdle: false)
        // Expansion moves the events out once. Arrival predicates can still
        // read the source's observations while that stream is being consumed.
        var events: Events?

        init(order: PendingOrder) { events = Events(order: order) }
    }

    struct Events: Sendable {
        private var entries: [MachineOutcome<Machine>?] = []
        private var sampled: [Spec.Action: [MachineOutcome<Machine>?]]?

        init(order: PendingOrder) {
            if order == .sampled { sampled = [:] }
        }

        mutating func record(_ event: MachineOutcome<Machine>) {
            let entry: MachineOutcome<Machine>
            if case .step(var step) = event, case .live = step.binding {
                step.detach()
                entry = .step(step)
            } else {
                entry = event
            }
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
            for index in entries.indices {
                guard let event = entries[index] else { throw SystemMachineError.memberMismatch }
                entries[index] = nil
                if try !visit(event) { return false }
            }
            return true
        }
    }

    func take(for action: Spec.Action?) -> (prior: Events?, requested: Bool) {
        demand.withLock { state in
            if let action {
                guard order == .sampled, let prior = state.prior else {
                    return (nil, false)
                }
                return (prior.events?.selection(action), false)
            }
            guard order == .declared else { return (nil, false) }
            defer { state.prior?.events = nil }
            return (state.prior?.events, state.requested)
        }
    }
}

extension SystemMachine: CollectingOwner {
    fileprivate func enablednessBinding(
        order: PendingOrder, observingIdle: Bool, enclosing: OwnedProcess<Action>?, multipleMatches: Locked<Bool>?
    ) -> _AuthoredEnabledness.Binding? {
        guard snapshot.owned != nil else {
            let source = LinkedSource(machine: self, order: order, multipleMatches: multipleMatches)
            if observingIdle { source.requestIdle() }
            return .owned(source)
        }
        return .owned(OwnedSource(machine: self, order: order, observingIdle: observingIdle,
                                  turns: .init(multipleMatches: multipleMatches), enclosing: enclosing))
    }

    /// An authored guard uses its actual entry value. A standalone call
    /// has no frontier entry and leaves no evidence behind.
    @_documentation(visibility: internal)
    public static func _ownedEnabled(_ action: Action, on model: Spec.Model, query: _AuthoredCursor.Query = .observation) throws -> Bool {
        guard let root = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
        let configuration = Spec._refinementConfiguration(of: model)
        if let row = query.binding?.owner as? CompletedRow<Self> {
            guard let observed = row.endpoint(where: { Self(snapshot: $0).configuration == configuration && $0.owner.matches(model) })
            else { throw ExplorationError.configurationMismatch }
            return observed.enabled(action)
        }
        if let source = query.binding?.matching(OwnedSource<Spec>.self, where: {
            $0.machine.configuration == configuration && $0.machine.snapshot.owner.matches(model)
        }) {
            return try source.machine._ownedEnabled(action, query: query)
        }
        let machine = Self(owned: root, configuration: SystemConfiguration(value: configuration))
        return try machine._ownedEnabled(action, query: query)
    }

    @_documentation(visibility: internal)
    public func _ownedEnabled(_ action: Action, query: _AuthoredCursor.Query = .observation) throws -> Bool {
        guard let root = snapshot.owned else { throw SystemMachineError.memberMismatch }
        do {
            return try hasOwnedBinding(root, selected: action, reuse: turns(for: query.binding), query: query)
        } catch let failure as MachineActionEvaluationFailure<Action> {
            throw failure.reason
        }
    }

    var linkedSource: LinkedSource<Spec>? {
        guard let source = _AuthoredEnabledness.owner as? LinkedSource<Spec>, matchesLinked(source) else { return nil }
        return source
    }

    private func matchesLinked(_ source: LinkedSource<Spec>) -> Bool {
        source.machine.snapshot == snapshot && source.machine.hasSameConfiguration(as: self)
    }

    /// The prior endpoint can lend its observations, never a producer.
    var previousLinkedObservation: LinkedSource<Spec>.Observation? {
        guard case .move(let prior, _) = _AuthoredEnabledness.current,
              let source = prior as? LinkedSource<Spec>, matchesLinked(source) else { return nil }
        return source.observation
    }

    var collectedTurns: OwnedReadinessReuse<Spec>? {
        turns(for: _AuthoredEnabledness.current)
    }

    private func turns(for binding: _AuthoredEnabledness.Binding?) -> OwnedReadinessReuse<Spec>? {
        binding?.matching(OwnedSource<Spec>.self) {
            $0.machine.snapshot == snapshot && $0.machine.hasSameConfiguration(as: self)
        }?.turns
    }

    /// Direct claim reads have the lifetime of that read. A checker already
    /// bound to the receiver keeps its demands through admission.
    func withClaimSource<T>(_ body: () throws -> T) rethrows -> T {
        if snapshot.owned == nil || collectedTurns != nil { return try body() }
        return try PendingSource(self).collect(body)
    }
}
