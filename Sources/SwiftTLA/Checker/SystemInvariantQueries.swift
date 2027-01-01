// Leaves are already the authored value. Only a holder needs to build
// a projection to hide linked roles and preserve the owned copy IDs.
extension ModelDefinition {
    @_documentation(visibility: internal)
    public typealias _OwnedState = Self
    @_documentation(visibility: internal)
    public static func _ownedState(_ model: Self) -> Self { model }
    @_documentation(visibility: internal)
    public static func _ownedModel(_ model: Self) -> Self { model }
}

/// The typed, public part of a composed snapshot. Implementations omit linked
/// members and use each owned child's projection, preserving copy identifiers.
@_documentation(visibility: internal)
public protocol _OwnedSystemProjection: SystemSpecification {
    associatedtype _OwnedState
    static func _ownedState(_ model: Model) -> _OwnedState
}

/// Only a closed set of owned roles can reconstruct this owner from public state.
@_documentation(visibility: internal)
public protocol _OwnedSystemLoading: _OwnedSystemProjection {
    static func _ownedModel(_ state: _OwnedState) -> Model
}

/// The selector maps only this owner's authored invariants to checker properties.
@_documentation(visibility: internal)
public protocol _SystemInvariantQueries: SystemSpecification {
    associatedtype _Invariant
    static func _property(_ invariant: _Invariant) -> Property
}

/// A nonempty set of obligations with no linked private observations.
@_documentation(visibility: internal)
public protocol _SystemInvariantAggregate: SystemSpecification {}

extension SystemSnapshot where Spec: _OwnedSystemProjection {
    @_documentation(visibility: internal)
    public typealias _OwnedState = Spec._OwnedState

    @_documentation(visibility: internal)
    public static func _ownedState(_ model: Spec.Model) -> _OwnedState { Spec._ownedState(model) }

    @_documentation(visibility: internal)
    public static func _ownedState(_ machine: Self) throws -> Spec._OwnedState { try machine.ownedState }

    /// The parent's own fields and recursively owned state at this instant.
    public var ownedState: Spec._OwnedState {
        get throws { try Spec._ownedState(_systemModelForStep()) }
    }
}

extension SystemSnapshot where Spec: _OwnedSystemLoading {
    @_documentation(visibility: internal)
    public static func _ownedModel(_ state: Spec._OwnedState) -> Spec.Model { Spec._ownedModel(state) }
}

extension SystemSnapshot where Spec: _SystemInvariantQueries {
    /// Evaluate only the selected invariant at the current, settled snapshot.
    public func satisfies(_ invariant: Spec._Invariant) throws -> Bool {
        try violatedInvariants(checking: [Spec._property(invariant)], atLevel: 1).isEmpty
    }
}

extension SystemSnapshot where Spec: _SystemInvariantAggregate {
    /// Evaluate the parent and every owned role in the checker's normal order.
    public var satisfiesAll: Bool {
        get throws { try violatedInvariants(checking: Set(Self.invariantProperties), atLevel: 1).isEmpty }
    }
}

extension SystemSnapshot {
    public static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { Spec.authoredInvariantLocations }

    public static var invariantProperties: [Property] {
        var properties: [Property] = []
        for claim in Spec.claims {
            if case .invariant = claim.kind { properties.append(claim.property) }
        }
        properties += Spec.members.flatMap(\.claims.invariants)
        if let overfill = Spec.queueOverfill { properties.append(overfill) }
        if let unaccepted = Spec.unacceptedMessage { properties.append(unaccepted) }
        if let stuck = Spec.stuckMailbox { properties.append(stuck) }
        return properties
    }

    public static var reachabilityProperties: [Property] {
        var properties: [Property] = []
        for claim in Spec.claims {
            if case .reachable = claim.kind { properties.append(claim.property) }
        }
        return properties + Spec.members.flatMap(\.claims.goals)
    }

    public static var refinementProperties: [Property] {
        Spec.claims.compactMap { claim in
            guard case .refinement = claim.kind else { return nil }
            return claim.property
        }
    }

    public static var formalPropertyNames: [Property: String] {
        var names: [Property: String] = [:]
        for claim in Spec.claims { names[claim.property] = claim.name }
        for member in Spec.members { names.merge(member.claims.formalNames) { first, _ in first } }
        if let overfill = Spec.queueOverfill { names[overfill] = SystemFormalNames.overfillCheckName }
        if let unaccepted = Spec.unacceptedMessage { names[unaccepted] = SystemFormalNames.unacceptedCheckName }
        if let stuck = Spec.stuckMailbox { names[stuck] = SystemFormalNames.stuckCheckName }
        return names
    }

    /// A box's claim is shown as `role.name`, and a claim of a box of a box as `role.role.name`.
    public static var propertyDisplayNames: [Property: String] {
        var names = formalPropertyNames
        for member in Spec.members { names.merge(member.claims.displayNames) { _, display in display } }
        return names
    }

    public static var checksDeadlock: Bool { Spec._ownerChecksDeadlock && Spec.members.allSatisfy(\.checksDeadlock) }
    public static var hasProcess: Bool { Spec._ownerTurnCount > 0 || Spec.members.contains(where: \.hasProcess) }
    @_documentation(visibility: internal)
    public var _hasUnfinishedProcess: Bool {
        get throws {
            if let root = snapshot.owned { return !root._finished }
            if Spec._ownerTurnCount > 0, try !Spec._ownerFinished(snapshot._systemModelForStep()) { return true }
            return try snapshot.members.contains { try $0.machines.contains { try $0._hasUnfinishedProcess } }
        }
    }

    /// The model's own claims are named by their properties; a member's claim by its role and its Swift name.
    public static var claimSwiftNames: [Property: String] {
        var names: [Property: String] = [:]
        for claim in Spec.claims {
            switch claim.kind {
            case .refinement(let name, _), .invariant(let name, _), .move(let name, _): names[claim.property] = name
            default: names[claim.property] = claim.name
            }
        }
        for member in Spec.members { names.merge(member.claims.swiftNames) { first, _ in first } }
        return names
    }

    /// The report's queue bound: the largest capacity of a wire, which bounds every queue. Nil without a wire.
    public static var wireQueueCapacity: Int? { capacities.max() }

    /// The author's struct at `snapshot`, as a claim reads it: each box at its state, the messages waiting on the
    /// model's own wires (`pendingDeliveries`) and whether the model is idle (`isIdle`).
    static func model(at snapshot: SystemSnapshot, reading query: _AuthoredCursor.Query = .observation,
                      observing: _SystemObservation = .idle, exhaustive: Bool = true,
                      reception: (Int, Front) -> Void = { _, _ in }) throws -> Spec.Model {
        guard observing != .fields else { return try snapshot._systemModelForStep() }
        let endpoint = (query.binding?.owner as? CompletedRow<Self>)?.endpoint { $0 == snapshot }
        let row = endpoint?.readiness
        if let root = snapshot.owned {
            var value = root
            if case .owned(let observed) = row {
                value._observeOwned(observed)
            } else {
                value._observeOwned(try snapshot.observeOwned(value, exhaustive: exhaustive,
                                                             reuse: exhaustive ? snapshot.turns(for: query.binding) : nil,
                                                             inspectedSites: row?.inspected ?? [:]))
            }
            guard let model = value as? Spec.Model else {
                throw ModelCompositionError.typeMismatch("invariant owner", Spec.Model.self, type(of: value))
            }
            return model
        }
        let models = snapshot.models
        let shape = snapshot.shape(for: models.members)
        let idle: LinkedReadiness?
        // An actor constraint reads the completed source after the raw row has established busy.
        // The destination may still have outstanding work, so match the exact prior endpoint.
        var network: LinkedSource<Spec>?
        if observing == .idle {
            if case .incomplete = row, let endpoint {
                network = try endpoint.network(for: snapshot)
            } else if exhaustive, row == nil {
                network = query.binding?.matching(LinkedSource<Spec>.self) {
                    $0.machine.snapshot == snapshot && $0.machine.hasSameConfiguration(as: snapshot)
                }
            }
        }
        switch (observing, network?.completedIdle ?? row) {
        case (.idle, .linked(let observed)): idle = observed
        case (.idle, .incomplete(_, let complete)):
            guard let network else { throw ReadinessError.missingLinkedSource }
            let result = try complete(snapshot, .init(binding: .owned(network)))
            network.demand.withLock { $0.idle = .linked(result) }
            idle = result
        case (.idle, _) where network?.enclosingSites != nil
            && !SystemScheduling.isIdle(length: models.queues.map(\.count), enabled: [], membersIdle: true):
            idle = .init(isIdle: false)
        case (.idle, _):
            let reading: _AuthoredCursor.Query
            if exhaustive, case .carried = row, let endpoint {
                reading = .init(binding: .owned(try endpoint.network(for: snapshot)))
            } else {
                reading = query
            }
            let inspected = try network?.enclosingSites?({ _ in true }) ?? row?.inspected ?? [:]
            idle = try snapshot.observeLinked(models, on: shape, exhaustive: exhaustive, reading: reading,
                                              inspectedSites: inspected, reception: reception)
        default: idle = nil
        }
        return try Spec.load(SystemModels(members: models.members, configuration: snapshot.settings, owner: snapshot.owner,
            wires: shape.wires.enumerated().map { index, wire in
                (wire.linkedMember, wire.carried == nil, wire.copyValue, models.queues[index].count)
            }, readiness: idle))
    }

    private typealias ClaimModel = (value: Spec.Model, observed: _SystemObservation)

    /// An earlier field-only claim can end this evaluation before an idle query is needed.
    private func model(observing system: _SystemObservation, loaded: inout ClaimModel?, reading query: _AuthoredCursor.Query,
                       reception: (Int, Front) -> Void = { _, _ in }) throws -> Spec.Model {
        if let loaded, loaded.observed.rawValue >= system.rawValue { return loaded.value }
        let value = try Self.model(at: snapshot, reading: query, observing: system, reception: reception)
        loaded = (value, system)
        return value
    }

    /// A standalone read shares a single demand across its selected predicates.
    /// The checker instead lends its source through admission and expansion.
    private func claimQuery(_ query: _AuthoredCursor.Query) -> _AuthoredCursor.Query {
        query.binding == nil && snapshot.owned != nil ? PendingSource(self).query : query
    }

    public func violatedInvariants(checking: Set<Property>, atLevel level: Int,
                                   reading query: _AuthoredCursor.Query) throws -> [Property] {
        let query = claimQuery(query)
        var violated: [Property] = []
        var loaded: ClaimModel?
        let unaccepted = Spec.unacceptedMessage.flatMap { checking.contains($0) ? $0 : nil }
        var fronts: [Int: Front] = [:]
        for claim in Spec.claims {
            guard case .invariant(let name, let holds) = claim.kind,
                  Self._checksInvariant(claim.property, named: name, in: checking) else { continue }
            let value = try model(observing: claim.observesSystem, loaded: &loaded, reading: query) { index, status in
                if unaccepted != nil { fronts[index] = status }
            }
            if try !holds(value, query) { violated.append(claim.property) }
        }
        let models = snapshot.models
        let parts = models.members
        for (index, member) in Spec.members.enumerated() {
            violated += try member.violated(parts[index], checking, level, index, query)
        }
        if !models.queues.isEmpty {
            let plan = shape(for: parts)
            if let overfill = Spec.queueOverfill, checking.contains(overfill),
               !SystemScheduling.withinCapacity(models.queues.map(\.count), capacities: plan.wires.map(\.capacity)) {
                violated.append(overfill)
            }
            if let unaccepted {
                CheckBreadcrumbs.current?.invariant(SystemFormalNames.unacceptedCheckName, at: nil)
                if try refusesAFront(from: models, on: plan, checked: fronts, reading: query) { violated.append(unaccepted) }
            }
            if let stuck = Spec.stuckMailbox, checking.contains(stuck) {
                let length = models.queues.map(\.count)
                // Only a waiting message makes the question worth a step: stop at the first step that can run.
                if length.contains(where: { $0 > 0 }) {
                    CheckBreadcrumbs.current?.invariant(SystemFormalNames.stuckCheckName, at: nil)
                    var canStep = false
                    try visitOutcomes(for: nil) { outcome in
                        guard case .step = outcome else { return true }
                        canStep = true
                        return false
                    }
                    if SystemScheduling.isStuck(length: length, hasSuccessor: canStep) { violated.append(stuck) }
                }
            }
        }
        return violated
    }

    public func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        let query = claimQuery(query)
        var matched: [Property] = []
        var loaded: ClaimModel?
        for claim in Spec.claims where checking.contains(claim.property) {
            if case .reachable(let holds) = claim.kind,
               try holds(model(observing: claim.observesSystem, loaded: &loaded, reading: query), query) {
                matched.append(claim.property)
            }
        }
        let parts = snapshot.members
        for (index, member) in Spec.members.enumerated() {
            matched += try member.reached(parts[index], checking, index, query)
        }
        return matched
    }

    public func temporalProperties(checking: Set<Property>)
        throws -> [Property: TemporalCondition<@Sendable (SystemSnapshot, SystemSnapshot) throws -> Bool>] {
        try _temporalBindings(checking: checking).mapValues { $0.condition._predicates() }
    }

    @_documentation(visibility: internal)
    public func _temporalBindings(checking: Set<Property>)
        throws -> [Property: _TemporalBinding<SystemSnapshot>] {
        var result: [Property: _TemporalBinding<SystemSnapshot>] = [:]
        for claim in Spec.claims where checking.contains(claim.property) {
            switch claim.kind {
            case .move(_, let holds):
                result[claim.property] = (_TemporalPredicate.bind(.always(.move)) { .always(try holds($0, $1, $2)) }, nil)
            case .temporal(let bind):
                result[claim.property] = try bind(snapshot)
            case .invariant, .reachable, .refinement: continue
            }
        }
        let parts = snapshot.members
        for (index, member) in Spec.members.enumerated() {
            try result.merge(member.temporal(parts[index], checking, index)) { first, _ in first }
        }
        return result
    }

    public func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] {
        try _temporalBindings(checking: checking).compactMapValues { $0.ids }
    }

    /// Each wire is weakly fair: a message its receiver can take is delivered.
    /// Each box keeps its own fairness: the wires of a box that is a system stay weakly fair, as `role.deliver_...`.
    public func fairnessConditions() throws -> [MachineFairnessCondition<SystemSnapshot, Action>] {
        try Self._memberFairness(configuration: configuration, pools: snapshot.settings.pools)
    }

    @_documentation(visibility: internal)
    public static func _memberFairness(configuration: Spec.Configuration, pools: MemberIDPools) throws
        -> [MachineFairnessCondition<SystemSnapshot, Action>] {
        let members = Spec.members
        let all = Spec.wires.flatMap { wire -> [SystemWire<Spec>] in
            guard let bind = wire.bind else { return [wire] }
            // The copies in one dictionary are the ids of their model's pool, whichever path bounded it.
            let role = members[wire.linkedMember].role
            let model = Self._systemCopyRoles.first { $0.role == role }?.model
            let count = model.flatMap { pools.sizes[$0] } ?? 0
            return (0..<count).map { bind($0 + 1) }
        }
        var conditions: [MachineFairnessCondition<SystemSnapshot, Action>] = all.map { wire in
            let delivery = wire.delivery
            let name = SystemFormalNames.deliveryStepName(from: wire.senderRole(in: members), effect: wire.effect)
                + (wire.carried != nil ? wire.copyValue.map { "[\($0)]" } ?? "" : "")
            return (name: name, isStrong: false, matches: { $0 == delivery }, changes: nil)
        }
        conditions += try Spec._ownerFairness(configuration)
        for (index, member) in members.enumerated() {
            conditions += try member.fairness(configuration, pools, index)
        }
        return conditions
    }

    public func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {
        for claim in Spec.claims where checking.contains(claim.property) {
            if case .refinement(_, let check) = claim.kind {
                try check(self, visitor)
            }
        }
    }

    // Bound declarations have already been checked on their own initial rows.
    // The graph takes no new configuration decisions for each combination.
    public func assumptionsHold() throws -> Bool { true }

    public static var stateConstraintNames: [String] {
        Spec._stateConstraints.map(\.name) + Spec.members.flatMap(\.stateConstraintNames)
    }

    public static var hasStateConstraintForReport: Bool? { stateConstraintNames.isEmpty ? nil : true }

    /// The holder's getter sees the same complete value as the author. A stored-field
    /// filter needs no probe of an unrelated process or delivery.
    public func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        var loaded: ClaimModel?
        for constraint in Spec._stateConstraints {
            if try !constraint.holds(model(observing: constraint.observesSystem, loaded: &loaded, reading: query), query) { return false }
        }
        let members = snapshot.members
        for (index, member) in Spec.members.enumerated() {
            if try !member.holdsConstraints(members[index], index, query) { return false }
        }
        return true
    }

    public static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? {
        guard !Spec._actionConstraints.isEmpty || Spec.members.contains(where: { $0.allowsStep != nil }) else { return nil }
        return { source, successor, query in try source.allowsTransition(to: successor, reading: query) }
    }

    public static var actionConstraintNames: [String] {
        Spec.members.flatMap(\.actionConstraintNames) + Spec._actionConstraints.map(\.name)
    }

    private func allowsTransition(to successor: Self, reading query: _AuthoredCursor.Query) throws -> Bool {
        // A step in a sibling still has to satisfy an unchanged member's transition predicate.
        var endpoints: ([SystemMemberState], [SystemMemberState])?
        for (index, member) in Spec.members.enumerated() {
            guard let allows = member.allowsStep else { continue }
            let pair = endpoints ?? (snapshot.members, successor.snapshot.members)
            endpoints = pair
            if try !allows(pair.0[index], pair.1[index], index, query) { return false }
        }
        var before: ClaimModel?
        var after: ClaimModel?
        for constraint in Spec._actionConstraints {
            let from = try model(observing: constraint.observesSystem, loaded: &before, reading: query)
            let to = try successor.model(observing: constraint.observesSystem, loaded: &after, reading: query)
            if try !constraint.allows(from, to, query) { return false }
        }
        return true
    }

    public func hasSameConfiguration(as other: Self) -> Bool { configuration == other.configuration }
}

/// A claim over the full system, including its members and queued deliveries.
public struct SystemClaim<Spec: SystemSpecification>: Sendable {
    enum Kind: Sendable {
        case invariant(swiftName: String, @Sendable (Spec.Model, _AuthoredCursor.Query) throws -> Bool)
        case move(swiftName: String, @Sendable (SystemSnapshot<Spec>, SystemSnapshot<Spec>, _AuthoredCursor.Query) throws -> Bool)
        case reachable(@Sendable (Spec.Model, _AuthoredCursor.Query) throws -> Bool)
        case temporal(@Sendable (SystemSnapshot<Spec>) throws -> _TemporalBinding<SystemSnapshot<Spec>>)
        case refinement(swiftName: String, @Sendable (SystemSnapshot<Spec>, any _RefinementVisitor<SystemSnapshot<Spec>>) throws -> Void)
    }

    let property: Spec.Property
    let name: String
    let kind: Kind
    private(set) var observesSystem: _SystemObservation = .idle

    public static func invariant(_ property: Spec.Property, name: String, swiftName: String? = nil,
                                 observesSystem: _SystemObservation = .idle,
                                 _ holds: @escaping @Sendable (Spec.Model, _AuthoredCursor.Query) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .invariant(swiftName: swiftName ?? name, holds), observesSystem: observesSystem)
    }

    /// The typed predicate reads the destination with the complete source bound as `previous`. A field read
    /// does not probe any other enabled turn at either end of the move.
    public static func move(_ property: Spec.Property, name: String, swiftName: String, observesSystem: _SystemObservation,
                            _ holds: @escaping @Sendable (Spec.Model, Spec.Model, _AuthoredCursor.Query) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .move(swiftName: swiftName) { before, after, query in
            try _authoredMove(from: before, to: after, load: { snapshot in
                try SystemSnapshot<Spec>.model(at: snapshot, reading: query, observing: observesSystem)
            }) { try holds($0, $1, query) }
        }, observesSystem: observesSystem)
    }

    public static func reachable(_ property: Spec.Property, name: String, observesSystem: _SystemObservation = .idle,
                                 _ holds: @escaping @Sendable (Spec.Model, _AuthoredCursor.Query) throws -> Bool) -> Self {
        Self(property: property, name: name, kind: .reachable(holds), observesSystem: observesSystem)
    }

    /// The checked shape binds the getter without asking it for an initial truth value.
    public static func temporal(_ property: Spec.Property, name: String, observesSystem: _SystemObservation = .idle,
                                readsEnabledness: Bool = false, shape: TemporalCondition<_TemporalScope>,
                                move: (@Sendable (Spec.Model, Spec.Model, _AuthoredCursor.Query) throws -> TemporalProperty)? = nil,
                                _ formula: @escaping @Sendable (Spec.Model, _AuthoredCursor.Query) throws -> TemporalProperty) -> Self {
        typealias State = SystemSnapshot<Spec>
        return Self(property: property, name: name, kind: .temporal { _ in
            let needsReadiness = readsEnabledness || observesSystem == .idle
            let condition = _TemporalPredicate<State>.bind(shape, needsReadiness: needsReadiness) { state, nextState, query in
                let model = try State.model(at: state, reading: query, observing: observesSystem)
                guard let move, nextState != state else { return try formula(model, query) }
                let next = try State.model(at: nextState, reading: query, observing: observesSystem)
                return try move(model, next, query)
            }
            return (condition, nil)
        }, observesSystem: observesSystem)
    }

    /// The fixed key domain is independent of the current values of the claim.
    public static func temporal<Key: Hashable & Sendable>(
        _ property: Spec.Property, name: String, observesSystem: _SystemObservation = .idle,
        readsEnabledness: Bool = false, ids: @escaping @Sendable (Spec.Model) throws -> [Key],
        eachId word: @escaping @Sendable (_TemporalPredicate<SystemSnapshot<Spec>>) -> TemporalCondition<_TemporalPredicate<SystemSnapshot<Spec>>>,
        _ holds: @escaping @Sendable (Spec.Model, _AuthoredCursor.Query) throws -> TotalMap<Key, Bool>
    ) -> Self {
        typealias State = SystemSnapshot<Spec>
        return Self(property: property, name: name, kind: .temporal { start in
            let keys = try ids(start._systemModelForStep())
            return _TemporalPredicate<State>.keyed(ids: keys, needsReadiness: readsEnabledness || observesSystem == .idle,
                word: word) { state, query in
                let model = try State.model(at: state, reading: query, observing: observesSystem)
                return try holds(model, query)
            }
        }, observesSystem: observesSystem)
    }
}
