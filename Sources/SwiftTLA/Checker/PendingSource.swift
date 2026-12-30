package enum ReadinessError: Error, Equatable, Sendable {
    case wrongSourceType
    case wrongSnapshotType
    case sourceSnapshotMismatch
    case missingRowEndpoint
    case missingMemberSource
    case missingLinkedSource
    case missingAssertionSource
    case missingSample
    case bindingAlreadyConsumed
}

/// The frontier owns only evidence demanded before the source was admitted.
/// A skipped arrival drops its demand with the local entry. The checker removes
/// an admitted entry from the queue before consuming its occurrences.
struct PendingSource<Machine: StateMachine>: Sendable {
    let machine: Machine
    private var binding: _AuthoredEnabledness.Binding?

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

    var linkedIdle: (any LinkedIdleSource<Machine.Action>)? {
        guard case .owned(let owner) = binding else { return nil }
        return owner as? any LinkedIdleSource<Machine.Action>
    }

    // Only the query borrows the enclosing sample. Keeping this projection
    // out of the stored child avoids a parent → child → parent retain cycle.
    func borrowing(_ sites: @escaping SampleSites<Machine.Action>) -> Self {
        guard let network = linkedIdle else { return self }
        var result = self
        result.binding = .owned(network.borrowing(sites))
        return result
    }

    var query: _AuthoredCursor.Query { .init(binding: binding) }

    func query(from prior: Self?) -> _AuthoredCursor.Query {
        guard case .owned(let before) = prior?.binding, case .owned(let after) = binding else { return query }
        return .init(binding: .move(before, after))
    }

    /// Only the producer for this entry can consume its saved attempts.
    var cursor: _AuthoredCursor? {
        guard case .owned(let owner) = binding else { return nil }
        return _AuthoredCursor(collecting: owner)
    }

    /// Only discarded arrivals need this drain. Resume the same choice sequence
    /// demanded by the constraint. No successor from this row will be admitted.
    func inspectArrival() throws {
        if Machine._checksArrivalEvaluation { try visit { _ in true } }
    }

    func visit(for action: Machine.Action? = nil, keepingReadiness: Bool = false,
               _ visitor: (MachineOutcome<Machine>) throws -> Bool) throws {
        let resume: _AuthoredCursor?
        if keepingReadiness, let source = binding?.owner as? any ObservingIdle {
            resume = _AuthoredCursor(collecting: source.retainingReadiness)
        } else {
            resume = cursor
        }
        try machine.visitOutcomes(for: action, resuming: resume, visitor)
    }
}

// A bound member sees a selected action even when its owner consumes the whole row.
@usableFromInline enum PendingOrder: Sendable { case declared, sampled, member }

fileprivate protocol PendingMember: Sendable {
    associatedtype Machine: StateMachine
    var machine: Machine { get }
}

extension PendingSource: PendingMember {}

/// A role belongs to one concrete source. A pending network addresses it by
/// box and copy. A sealed projection includes the row and all enclosing boxes.
struct PendingMembers<Role: Hashable & Sendable>: Sendable {
    private let members = Locked<[Role: any PendingMember]>([:])

    func source<Child: StateMachine>(_ child: Child, at role: Role,
                                     multipleMatches: Locked<Bool>? = nil) throws -> PendingSource<Child> {
        try members.withLock { children -> PendingSource<Child> in
            if let stored = children[role] {
                guard let pending = stored as? PendingSource<Child> else {
                    throw ModelCompositionError.typeMismatch("pending \(role)", PendingSource<Child>.self, type(of: stored))
                }
                return pending
            }
            let pending = PendingSource(child, order: .member, multipleMatches: multipleMatches)
            children[role] = pending
            return pending
        }
    }
}

private protocol CollectingOwner<Action>: StateMachine {
    func enablednessBinding(order: PendingOrder, observingIdle: Bool, enclosing: OwnedProcess<Action>?,
                            multipleMatches: Locked<Bool>?) -> _AuthoredEnabledness.Binding?
}

@usableFromInline protocol CollectedEnabledness: Sendable {
    var order: PendingOrder { get }
}

/// The receiver runs its typed operation. A checker can also lend it observations
/// from the current row or from the suspended row that produced an arrival.
@usableFromInline enum _AuthoredEnabledness {
    @usableFromInline enum Binding: Sendable {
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
    case incomplete([WireStorage.Role: [Int: Bool]], @Sendable (any ScheduledSystem, _AuthoredCursor.Query) throws -> LinkedReadiness)
    // The local site numbers of a scalar member projected out of a network row.
    case carried([Int: Bool])

    var inspected: [Int: Bool] {
        if case .carried(let sites) = self { return sites }
        return [:]
    }
}

private protocol ObservingIdle: CollectedEnabledness {
    var completedIdle: RowIdle? { get }
    var retainingReadiness: Self { get }
}

/// A concrete source, never its VIEW representative. The same synchronous
/// binding answers getter demands and resumes the turn producer at expansion.
struct OwnedSource<Spec: SystemSpecification>: ObservingIdle {
    let machine: SystemSnapshot<Spec>
    let order: PendingOrder
    let observingIdle: Bool
    var turns = OwnedReadinessReuse<Spec>()
    var enclosing: OwnedProcess<Spec.Action>?

    var completedIdle: RowIdle? { observingIdle ? .owned(turns.completed()) : nil }

    // Keep the same demanded prefix and its consumed answers through the move constraints.
    var retainingReadiness: Self {
        Self(machine: machine, order: order, observingIdle: true, turns: turns, enclosing: enclosing)
    }
}

typealias SampleSites<Action> = @Sendable (@escaping @Sendable (Action) -> Bool) throws -> [Int: Bool]

/// Request a result from the source expansion without demanding any turn.
protocol LinkedIdleSource<Action>: CollectedEnabledness {
    associatedtype Action
    var sampling: Bool { get }
    func borrowing(_ sites: @escaping SampleSites<Action>) -> Self
    func finishSampling(_ missing: [Action])
    func requestIdle()
    var observedIdle: Bool? { get }
}

/// An exhaustive idle query has demanded the inside sites, but not the outside
/// inputs. Keep each demanded occurrence with its script until the source expands.
struct LinkedSource<Spec: SystemSpecification>: LinkedIdleSource, ObservingIdle {
    typealias Machine = SystemSnapshot<Spec>
    let machine: Machine
    let order: PendingOrder
    var multipleMatches: Locked<Bool>?

    var enclosingSites: SampleSites<Spec.Action>?

    func borrowing(_ sites: @escaping SampleSites<Spec.Action>) -> Self {
        var result = self
        result.enclosingSites = sites
        return result
    }

    /// A receiver may be suspended after a successful or refused attempt.
    /// Its script must not retain this source through the saved front.
    var choiceAttempt: _AuthoredCursor? {
        multipleMatches.map { _AuthoredCursor(script: ChoiceScript(multipleMatches: $0)) }
    }

    let demand = Locked((prior: Demand?.none, requested: false, idle: RowIdle?.none, fronts: [Int: Receipt](),
                         sample: Sample?.none))

    // A child's local snapshot can equal a sibling's. Share only at its physical
    // role and copy ID in this concrete source, including for nested systems.
    fileprivate let members = PendingMembers<WireStorage.Role>()

    func member<Child: SystemMemberMachine>(
        _ child: Child, box: Int, copy: Int?
    ) throws -> PendingSource<Child>? {
        guard PendingSource<Child>.readsBindings || multipleMatches != nil else { return nil }
        let role = WireStorage.Role(index: box, copy: copy)
        let pending = try members.source(child, at: role, multipleMatches: multipleMatches)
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

    // A shuffled action can inspect several sites, and a site can offer
    // several actions. Only actual attempts answer the local question.
    struct Sample: Sendable {
        enum Answer: Sendable { case refused, blocked, enabled }
        var sites: [Int: Answer] = [:]
        var missing: [Spec.Action]?

        mutating func observe(_ event: MachineOutcome<Machine>, at site: Int) {
            switch event {
            case .step: sites[site] = .enabled
            case .capacityRejected: if sites[site] != .enabled { sites[site] = .blocked }
            case .attempt: if sites[site] == nil { sites[site] = .refused }
            }
        }
    }

    var sampling: Bool { demand.withLock { $0.sample != nil && $0.prior == nil } }

    // Only the delayed idle getter demands the remainder. The sample and
    // fairness reads have already finished, so no new draw or admission occurs.
    func finishSampling(_ missing: [Spec.Action]) {
        demand.withLock { state in
            guard state.sample != nil, state.prior == nil else { return }
            state.sample?.missing = missing
            guard state.idle == nil else { return }
            state.idle = .incomplete([:]) { snapshot, query in
                guard let machine = snapshot as? Machine else { throw ReadinessError.wrongSnapshotType }
                return try machine.requireLinkedSource(reading: query).completeSample(reading: query)
            }
        }
    }

    /// A delayed member getter needs only its own slots, never an unrelated
    /// sibling's. Remove them from the original sample before delivering them.
    func sampledMember<Child: SystemMemberMachine>(
        _ pending: PendingSource<Child>, box: Int
    ) -> PendingSource<Child> {
        guard pending.linkedIdle != nil, enclosingSites != nil || (order == .sampled && demand.withLock({
            $0.sample?.missing != nil || ($0.sample == nil && $0.idle != nil)
        })) else { return pending }
        return pending.borrowing { include in
            let match: @Sendable (Spec.Action) -> Bool = { action in
                guard let (index, input) = Spec._insideAction(action), index == box,
                      let local = input as? Child.Action else { return false }
                return include(local)
            }
            let row: RowIdle?
            if let enclosingSites {
                row = .carried(try enclosingSites(match))
            } else if sampling {
                let models = machine.models
                let shape = machine.shape(for: models.members)
                let readiness = try inspectSample(models, on: shape, including: match)
                return readiness.children[.init(index: box, copy: nil)] ?? [:]
            } else {
                row = completedIdle
            }
            return try machine.memberReadiness(row, at: box)?.inspected ?? [:]
        }
    }

    private func inspectSample(_ models: SystemModels, on shape: Machine.Shape,
                               including include: @Sendable (Spec.Action) -> Bool) throws -> Machine.RowReadiness {
        let missing = demand.withLock { state -> [Spec.Action] in
            var selected: [Spec.Action] = []
            state.sample?.missing?.removeAll { action in
                guard include(action) else { return false }
                selected.append(action)
                return true
            }
            return selected
        }
        for action in missing {
            try machine.visitBindings(.linked(models, shape), selected: action, room: { true }, inputs: false,
                                      qualified: true, consuming: true, fronts: self) { _ in true }
        }
        let inspected = try demand.withLock { state throws -> [Int: Bool] in
            guard let sample = state.sample else { throw ReadinessError.missingSample }
            return sample.sites.compactMapValues { $0 == .blocked ? nil : $0 == .enabled }
        }
        var readiness = Machine.RowReadiness(models)
        try readiness.restore(inspected, from: machine, on: shape, models: models)
        return readiness
    }

    private func completeSample(reading query: _AuthoredCursor.Query) throws -> LinkedReadiness {
        let models = machine.models
        let shape = machine.shape(for: models.members)
        let readiness = try inspectSample(models, on: shape) { _ in true }
        let result = try readiness.complete(models, on: shape, reading: query)
        demand.withLock { $0.sample = nil }
        return result
    }

    func requestIdle() {
        guard order == .sampled else { return demand.withLock { $0.requested = true } }
        // A nonempty queue alone settles the delayed idle predicate. Never
        // dispatch a receiver just to prove that it has a pending message.
        let empty = SystemScheduling.isIdle(length: machine.models.queues.map(\.count), enabled: [], membersIdle: true)
        demand.withLock { state in
            guard state.prior == nil else { return }
            if empty || Spec.members.contains(where: { $0.provider?.hasTransport == true }) { state.sample = Sample() }
            if !empty { state.idle = .linked(.init(isIdle: false)) }
        }
    }
    var retainingReadiness: Self {
        requestIdle()
        return self
    }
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

        init(order: PendingOrder) {
            // A member lends answers by site. Only a source expanded as a
            // whole row or a sampled action can consume the event sequence.
            if order != .member { events = Events(order: order) }
        }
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
                guard let event = entries[index] else { throw ModelCompositionError.consumedOccurrence(slot: index) }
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

extension SystemSnapshot: CollectingOwner {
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
        guard let root = model as? any _LinkedComposable else {
            throw ModelCompositionError.missingBinding(Spec.Model.self, "owned execution")
        }
        let configuration = Spec._refinementConfiguration(of: model)
        if let row = query.binding?.owner as? CompletedRow<Self> {
            var configured = false
            guard let observed = row.endpoint(where: {
                guard $0.configuration == configuration else { return false }
                configured = true
                return $0.owner.matches(model)
            }) else {
                if !configured { throw ExplorationError.configurationMismatch }
                throw ReadinessError.missingRowEndpoint
            }
            // The enclosing network can mask a local turn for lack of room.
            // Use this member’s inspected sites, including any sites its idle
            // observation just completed, rather than the enclosing verdict.
            if case .carried = observed.readiness {
                return try observed.snapshot._ownedEnabled(action, query: query)
            }
            if let answer = observed.enabled(action) { return answer }
            guard let local = try observed.local else { throw ReadinessError.missingMemberSource }
            return try local.machine._ownedEnabled(action, query: local.query)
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
        guard let root = snapshot.owned else { throw ModelCompositionError.missingBinding(Spec.Model.self, "owned enabledness") }
        do {
            let row = query.binding?.owner as? CompletedRow<Self>
            return try hasOwnedBinding(root, selected: action, reuse: turns(for: query.binding),
                                       inspectedSites: row?.observation(at: self)?.inspected ?? [:], query: query)
        } catch let failure as MachineActionEvaluationFailure<Action> {
            throw failure.reason
        }
    }

    func requireLinkedSource(reading query: _AuthoredCursor.Query) throws -> LinkedSource<Spec> {
        guard let source = query.binding?.owner as? LinkedSource<Spec> else { throw ReadinessError.missingLinkedSource }
        try validateCollection(source)
        return source
    }

    func linkedSource(reading query: _AuthoredCursor.Query) -> LinkedSource<Spec>? {
        guard let source = query.binding?.owner as? LinkedSource<Spec>, matchesLinked(source) else { return nil }
        return source
    }

    private func matchesLinked(_ source: LinkedSource<Spec>) -> Bool {
        source.machine.snapshot == snapshot && source.machine.hasSameConfiguration(as: self)
    }

    /// The prior endpoint can lend its observations, never a producer.
    func previousLinkedObservation(reading query: _AuthoredCursor.Query) -> LinkedSource<Spec>.Observation? {
        guard case .move(let prior, _) = query.binding,
              let source = prior as? LinkedSource<Spec>, matchesLinked(source) else { return nil }
        return source.observation
    }

    func turns(for binding: _AuthoredEnabledness.Binding?) throws -> OwnedReadinessReuse<Spec>? {
        if let row = binding?.owner as? CompletedRow<Self>,
           let endpoint = row.endpoint(where: { $0 == self && $0.hasSameConfiguration(as: self) }),
           let local = try endpoint.local {
            return (local.query.binding?.owner as? OwnedSource<Spec>)?.turns
        }
        return binding?.matching(OwnedSource<Spec>.self) {
            $0.machine.snapshot == snapshot && $0.machine.hasSameConfiguration(as: self)
        }?.turns
    }
}
