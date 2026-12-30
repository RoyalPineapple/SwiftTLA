// The checker's view of a system: its initial states, its successors (the steps of SystemMachine.swift), its claims,
// its fairness and its reports. Built-in claims ask `SystemScheduling` too.

extension SystemMachine {
    @_documentation(visibility: internal)
    public static var _modelDeclarationName: String { Spec.name }
    @_documentation(visibility: internal)
    public static var _compilationIdentity: String { "system " + Spec.name }

    // MARK: Starting

    /// Every combination of the boxes' initial states for `configuration`, with every queue empty.
    public static func initialMachines(configuration: Spec.Configuration) throws -> [Self] {
        try initialMachines(configuration: configuration, copies: [:])
    }

    /// The check's bound on each of the model's dictionary members, by its path from this model: `kitchen.cooks` for
    /// the top model of the check, `cooks` for the kitchen itself. A running app's machine has none.
    public var copyBounds: [String: Int] {
        let sizes = snapshot.configuration.pools.sizes
        let bounds = Self._systemCopyRoles.compactMap { role in sizes[role.model].map { (role.role, $0) } }
        return Dictionary(bounds, uniquingKeysWith: { first, _ in first })
    }

    /// The starts of a check that bounds each dictionary member, by its path from the model: `["devices": 3]` takes
    /// every id parameter of the copies in `devices` over a pool of three ids, and `["kitchen.cooks": 2]` bounds the
    /// copies `cooks` held by the member `kitchen`. Every dictionary member at any depth needs one. Copies of one model
    /// share one pool of ids, so their bounds must be equal.
    public static func initialMachines(configuration: Spec.Configuration, copies bounds: [String: Int]) throws -> [Self] {
        let pools = try memberPools(bounds)
        var checking: _FixedConfiguration? = .init()
        let rows = try _memberStarts(configuration: configuration, binding: .init(supplied: [], pools: pools), checking: &checking)
        if let error = checking?.unavailable { throw error }
        return rows
    }

    private static func memberPools(_ bounds: [String: Int]) throws -> MemberIDPools {
        var pools = MemberIDPools()
        let roles = _systemCopyRoles
        for (path, count) in bounds.sorted(by: { $0.key < $1.key }) {
            let models = roles.filter { $0.role == path }.map(\.model)
            guard !models.isEmpty, count >= 0 else { throw SystemMachineError.copiesBound(path, roles.map(\.role)) }
            for model in models {
                if let other = pools.sizes[model], other != count {
                    throw SystemMachineError.copiesBoundsDiffer(path, roles.filter { $0.model == model }.map(\.role))
                }
                pools.sizes[model] = count
            }
            pools.bounds[path] = count
        }
        if let unbounded = roles.first(where: { bounds[$0.role] == nil }) {
            throw SystemMachineError.copiesUnbounded(unbounded.role)
        }
        return pools
    }

    @_documentation(visibility: internal)
    public static func _memberStarts(
        configuration: Spec.Configuration, binding: SystemLinkReference.Start, checking: inout _FixedConfiguration?
    ) throws -> [Self] {
        guard requiredLinks == binding.supplied else { throw SystemMachineError.unresolvedLink(Spec.name) }
        let pools = binding.pools
        if let values = try ownedStarts(configuration: configuration, pools: pools, checking: &checking) { return values }
        let starts = try boundMembers(pools: pools) { member, start in
            try member.initial(configuration, start, &checking)
        }
        let sizes = starts.map(\.count)
        var carried = SystemConfiguration(value: configuration)
        carried.pools = pools
        // Each construction receives its actual member values. Keep the
        // holder's choice outermost, as it is for a holder without links.
        var byOwnerChoice: [[Self]] = []
        try ChoiceEnumeration.forEachCombination(sizes: sizes) { taken in
            let members = zip(starts, taken).map { $0[$1] }
            let roots = try Spec._networkRoots(SystemModels(members: members, configuration: carried))
            guard !roots.isEmpty else { return }
            let installed = try Self.installingDrivers(in: members, from: nil)
            for (index, model) in roots.enumerated() {
                if index == byOwnerChoice.count { byOwnerChoice.append([]) }
                let parts = SystemModels(members: installed, configuration: carried, owner: NetworkOwner(model))
                byOwnerChoice[index].append(try Self(loading: parts))
            }
        }
        let result = byOwnerChoice.flatMap { $0 }
        try checking?.checkHolder(Spec.self, starts: result) { try $0._systemModelForStep() }
        return result
    }

    /// Starts the model from one of its initial states, each equally likely when there are several.
    public static func makeMachine(configuration: Spec.Configuration) throws -> Self {
        var generator = SystemRandomNumberGenerator()
        return try makeMachine(configuration: configuration, using: &generator)
    }

    /// Starts the model from one of its initial states, each equally likely, drawn from `generator`.
    public static func makeMachine(configuration: Spec.Configuration,
                                   using generator: inout some RandomNumberGenerator) throws -> Self {
        var checking: _FixedConfiguration?
        return try _randomNativeOutcome(_memberStarts(configuration: configuration, binding: .root, checking: &checking),
                                        missing: .noInitialState, using: &generator)
    }

    /// Takes the step `action` and nothing more. Several outcomes take one at random, as `send(_:)` does; `send(_:)`
    /// also takes the inside steps after an input.
    public mutating func step(_ action: Action) throws {
        try step(action, picking: _applicationPicker())
    }

    /// Takes the step `action` as `step(_:)` does, with `generator` as the source of its random picks.
    public mutating func step(_ action: Action, using generator: inout some RandomNumberGenerator) throws {
        try step(action, picking: ChoicePicker(using: &generator))
    }

    /// Checking and replay require a unique outcome.
    public mutating func _step(_ action: Action) throws {
        try step(action, picking: nil)
    }

    private mutating func step(_ action: Action, picking picker: ChoicePicker?) throws {
        let step = try MachineRun<Self>.pick(using: picker) { trial, accept in
            try visitLive(action, inputOnly: false, resuming: .init(selecting: trial), accept)
        }
        guard let step else { throw GeneratedMachineError.noMatchingSuccessor(reason: RefusalReasons.unexplained) }
        self = step.successor
    }

    public func isEnabled(_ action: Action) throws -> Bool {
        var enabled = false
        // A live caller supplies a concrete ID. A bounded check still asks
        // whether this binding is in the check's declared roster.
        if snapshot.configuration.pools.sizes.isEmpty, Self._isInput(action), !Self._systemCopyRoles.isEmpty {
            try visitLive(action, inputOnly: true, resuming: .readiness) { _ in
                enabled = true
                return false
            }
        } else {
            do {
                try visitBindings(row, selected: action, room: { true }, resuming: .readiness) { event in
                    guard case .step(let step) = event, step.visible else { return true }
                    enabled = true
                    return false
                }
            } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
        }
        return enabled
    }

    private static func boundMembers<Part>(
        pools: MemberIDPools, _ read: (SystemMember<Spec>, SystemLinkReference.Start) throws -> Part
    ) throws -> [Part] {
        let targets = requiredLinks.union(Spec._links.map(\.role))
        return try Spec.members.enumerated().map { index, member in
            let bindings = Spec._bindings.filter { $0.box == index }
            let names = Set(bindings.map(\.requirement))
            guard bindings.count == names.count, bindings.allSatisfy({ targets.contains($0.target) }) else {
                throw SystemMachineError.unresolvedLink(member.role)
            }
            return try read(member, .init(supplied: names, pools: pools))
        }
    }

    // MARK: Recover a committed discovery prefix

    // A bound generic owner's packed record has no inverse for its payload-only roles.
    public func _recordedConfiguration() throws -> TLAStateProjection? {
        guard Spec._ownerRecord == nil,
              Self._systemCopyRoles.allSatisfy({ snapshot.configuration.pools.sizes[$0.model] != nil }) else { return nil }
        return try configuration.formalParameters()
    }

    public static func _recordedInitial(_ saved: TLAStateProjection, configuration: Configuration) throws -> Self? {
        try _recordedInitial(saved, configuration: configuration, copies: [:])
    }

    public static func _recordedInitial(_ saved: TLAStateProjection, configuration: Configuration,
                                        copies bounds: [String: Int]) throws -> Self? {
        let pools = try memberPools(bounds)
        return try _recordedMember(saved, configuration: configuration, binding: .init(supplied: [], pools: pools))
    }

    public static func _recordedMember(
        _ saved: TLAStateProjection, configuration: Configuration, binding: SystemLinkReference.Start
    ) throws -> Self? {
        guard Spec._ownerRecord == nil, requiredLinks == binding.supplied else { return nil }
        func fields(_ names: [String], of role: String) throws -> TLAStateProjection {
            try TLAStateProjection(validating: names.map { name in
                let field = SystemFormalNames.variableName(role: role, field: name)
                guard let token = TLAStateProjection.Token(validating: field), let value = saved.value(for: token),
                      let local = TLAStateProjection.Token(validating: name) else { throw ExplorationError.configurationMismatch }
                return .init(token: local, value: value)
            })
        }

        // Restore actual roles once, even when several requirements share the same receiver.
        let parts = try boundMembers(pools: binding.pools) { member, supplied in
            let state = try fields(member.machineType._formalFieldNames, of: member.role)
            guard let part = try member.recordedStart(configuration, supplied, state) else {
                throw ExplorationError.configurationMismatch
            }
            return part
        }
        let carried = SystemConfiguration(value: configuration, pools: binding.pools)
        let models = SystemModels(members: parts, configuration: carried)
        guard let owner = try Spec._recordedRoot(models, selecting: fields(Spec._ownerFieldNames, of: "self")) else { return nil }
        let root: Self
        if Spec._hasLinkedMembers {
            let installed = try Self.installingDrivers(in: parts, from: nil)
            root = try Self(loading: SystemModels(members: installed, configuration: carried, owner: NetworkOwner(owner)))
        } else {
            guard let value = owner as? any _LinkedComposable else { return nil }
            root = Self(owned: value, configuration: carried)
        }
        guard try root.formalProjection(of: root.snapshot) == saved else { return nil }
        return root
    }

    /// No candidate enumeration: an unrelated input domain could be the operation that trapped.
    public func _recordedAction(_ call: FormalActionCall) throws -> Action? {
        guard Spec._ownerRecord == nil,
              Self._systemCopyRoles.allSatisfy({ snapshot.configuration.pools.sizes[$0.model] != nil }) else { return nil }
        var result = try Spec._recordedOwnerAction(call, pools: snapshot.configuration.pools)
        let parts = snapshot.members
        let members = Spec.members
        for (index, member) in members.enumerated() {
            guard let action = try member.recordedAction(parts[index], call) else { continue }
            guard result == nil else { return nil }
            result = action
        }
        if Spec._hasLinkedMembers {
            for wire in Self.wires(for: parts) where Self.deliveryCall(wire, in: members) == call {
                guard result == nil else { return nil }
                result = wire.delivery
            }
        }
        return result
    }

    // MARK: Successors

    func collection(for cursor: _AuthoredCursor?) throws -> (any CollectedEnabledness)? {
        guard let source = cursor?.collection else { return nil }
        let stored: Self
        switch source {
        case let owner as OwnedSource<Spec>: stored = owner.machine
        case let network as LinkedSource<Spec>: stored = network.machine
        default: throw ExplorationError.configurationMismatch
        }
        guard stored.snapshot == snapshot, stored.hasSameConfiguration(as: self) else {
            throw ExplorationError.configurationMismatch
        }
        return source
    }

    public func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                              _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let pending = try collection(for: cursor)
        let actual = pending == nil ? cursor : nil
        let consuming = actual == nil && (selected == nil || pending?.order == .sampled)
        let owner = consuming ? pending as? OwnedSource<Spec> : nil
        try visitBindings(row, selected: selected, room: { true }, resuming: actual, source: actual == nil ? .roster : .external,
                          reuse: owner?.turns, consuming: consuming, observingIdle: owner?.observingIdle == true,
                          fronts: consuming ? pending as? LinkedSource<Spec> : nil, visit)
    }

    func inputCandidates() throws -> [Action] { try candidates(inputsOnly: true) }

    public func actionCandidates() throws -> [Action] { try candidates(inputsOnly: false) }

    func insideCandidates(from models: SystemModels, on shape: Shape) throws -> [Action] {
        var result = shape.wires.map(\.delivery)
        if Spec._ownerTurnCount > 0 {
            try Spec.visitOwnerTurns(models._root(as: Spec.Model.self)) { _, action in result.append(action) }
        }
        let parts = models.members
        for (index, member) in Spec.members.enumerated() {
            result += try member.candidates(parts[index])
        }
        return result
    }

    /// The model's input `action` as a message through a `@Linked` door names it: its public name and its values.
    public static func _systemFormalCall(for action: Action) throws -> FormalActionCall {
        if let own = Spec._ownAction(action) {
            let call = try Spec._ownerCall(own)
            guard let name = Spec._ownerInputs[call.name] else { throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }
            return FormalActionCall(name: name, arguments: call.arguments)
        }
        if let (call, _) = try Spec._inputCall(action) { return call }
        throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self))
    }

    /// The names of the arguments of the input `action`, as its member names them.
    public static func _systemFormalLabels(for action: Action) -> [String] {
        if let own = Spec._ownAction(action) { return Spec._ownerLabels(own) }
        return (try? Spec._inputCall(action)?.1) ?? []
    }

    public func formalCall(for action: Action) throws -> FormalActionCall {
        try Self.formalCall(for: action) {
            let parts = snapshot.members
            return (parts, snapshot.owned == nil ? Self.wires(for: parts) : [])
        }
    }

    private static func deliveryCall(_ wire: SystemWire<Spec>, in members: [SystemMember<Spec>]) -> FormalActionCall {
        let sender = wire.carried == nil ? members[wire.linkedMember].role : "self"
        return FormalActionCall(name: SystemFormalNames.deliveryStepName(from: sender, effect: wire.effect),
                                arguments: wire.copyValue.map { [$0] } ?? [])
    }

    /// Calls on the owner need no member projection. For a member or delivery,
    /// use the roster that existed before this particular occurrence.
    static func formalCall(for action: Action, at source: () -> ([SystemMemberState], [SystemWire<Spec>])) throws -> FormalActionCall {
        if let call = Spec._boundCall(action) { return call }
        if let own = Spec._ownAction(action) {
            let call = try Spec._ownerCall(own)
            return FormalActionCall(name: Spec._ownerInputs[call.name] ?? call.name, arguments: call.arguments)
        }
        let (parts, wires) = source()
        let members = Spec.members
        for wire in wires where action == wire.delivery { return deliveryCall(wire, in: members) }
        for (index, member) in members.enumerated() {
            if let call = try member.formalCall(parts[index], action) { return call }
        }
        throw GeneratedMachineError.noMatchingSuccessor(reason: "No part of the model takes \(action)")
    }

    // MARK: Claims

    public static var invariantProperties: [Property] {
        var properties: [Property] = []
        for claim in Spec.claims {
            if case .invariant = claim.kind { properties.append(claim.property) }
        }
        properties += Spec.members.flatMap(\.claims.invariants)
        if let overfill = Spec.queueOverfill { properties.append(overfill) }
        if let unaccepted = Spec.unacceptedMessage { properties.append(unaccepted) }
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
            if Spec._ownerTurnCount > 0, try !Spec._ownerFinished(snapshot._model(as: Spec.Model.self)) { return true }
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
        guard observing != .fields else { return try modelForStep(at: snapshot) }
        let row = (query.binding?.owner as? CompletedRow<Self>)?.observation(at: snapshot)
        if let root = snapshot.owned {
            var value = root
            let machine = Self(snapshot: snapshot)
            if case .owned(let observed) = row {
                value._observeOwned(observed)
            } else {
                value._observeOwned(try machine.observeOwned(value, exhaustive: exhaustive,
                                                             reuse: exhaustive ? machine.turns(for: query.binding) : nil))
            }
            guard let model = value as? Spec.Model else { throw SystemMachineError.memberMismatch }
            return model
        }
        let source = Self(snapshot: snapshot)
        let models = snapshot.models
        let shape = source.shape(for: models.members)
        let idle: LinkedReadiness?
        switch (observing, row) {
        case (.idle, .linked(let observed)): idle = observed
        case (.idle, .incomplete(let complete)): idle = try complete(snapshot)
        case (.idle, _): idle = try source.observeLinked(models, on: shape, exhaustive: exhaustive, reading: query, reception: reception)
        default: idle = nil
        }
        return try Spec.load(SystemModels(members: models.members, configuration: snapshot.configuration, owner: snapshot.owner,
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
        for claim in Spec.claims where checking.contains(claim.property) {
            guard case .invariant(_, let holds) = claim.kind else { continue }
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
                if try refusesAFront(from: models, on: plan, checked: fronts, reading: query) { violated.append(unaccepted) }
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
        try _temporalBindings(checking: checking).mapValues { $0._predicates() }
    }

    @_documentation(visibility: internal)
    public func _temporalBindings(checking: Set<Property>)
        throws -> [Property: TemporalCondition<_TemporalPredicate<SystemSnapshot>>] {
        var result: [Property: TemporalCondition<_TemporalPredicate<SystemSnapshot>>] = [:]
        for claim in Spec.claims where checking.contains(claim.property) {
            switch claim.kind {
            case .move(_, let holds):
                result[claim.property] = _TemporalPredicate.bind(.always(.move)) { .always(try holds($0, $1, $2)) }
            case .temporal(let shape, let move, let formula):
                result[claim.property] = Self.condition(shape, formula, move: move, observing: claim.observesSystem)
            case .temporalPerId(let shape, let ids):
                let model = try Self.model(at: snapshot, reading: .observation, observing: claim.observesSystem)
                result[claim.property] = .all(try ids(model, .observation).map {
                    Self.condition(shape, $0.formula, observing: claim.observesSystem)
                })
            case .invariant, .reachable, .refinement: continue
            }
        }
        let parts = snapshot.members
        for (index, member) in Spec.members.enumerated() {
            try result.merge(member.temporal(parts[index], checking, index)) { first, _ in first }
        }
        return result
    }

    private static func condition(
        _ shape: TemporalCondition<_TemporalScope>, _ formula: @escaping @Sendable (Spec.Model, _AuthoredCursor.Query) throws -> TemporalProperty,
        move: (@Sendable (Spec.Model, Spec.Model, _AuthoredCursor.Query) throws -> TemporalProperty)? = nil, observing: _SystemObservation
    ) -> TemporalCondition<_TemporalPredicate<SystemSnapshot>> {
        _TemporalPredicate.bind(shape, observesIdle: observing == .idle) { state, nextState, query in
            let model = try Self.model(at: state, reading: query, observing: observing)
            guard let move, nextState != state else { return try formula(model, query) }
            let next = try Self.model(at: nextState, reading: query, observing: observing)
            return try move(model, next, query)
        }
    }

    public func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] {
        var result: [Property: [String]] = [:]
        for claim in Spec.claims where checking.contains(claim.property) {
            guard case .temporalPerId(_, let ids) = claim.kind else { continue }
            let model = try Self.model(at: snapshot, reading: .observation, observing: claim.observesSystem)
            result[claim.property] = try ids(model, .observation).map(\.id)
        }
        let parts = snapshot.members
        for (index, member) in Spec.members.enumerated() {
            try result.merge(member.temporalIds(parts[index], checking)) { first, _ in first }
        }
        return result
    }

    /// Each wire is weakly fair: a message its receiver can take is delivered.
    /// Each box keeps its own fairness: the wires of a box that is a system stay weakly fair, as `role.deliver_...`.
    public func fairnessConditions() throws -> [MachineFairnessCondition<SystemSnapshot, Action>] {
        try Self._memberFairness(configuration: configuration, pools: snapshot.configuration.pools)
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

    public static var hasActionConstraint: Bool {
        !Spec._actionConstraints.isEmpty || Spec.members.contains { $0.allowsStep != nil }
    }

    public static var actionConstraintNames: [String] {
        Spec.members.flatMap(\.actionConstraintNames) + Spec._actionConstraints.map(\.name)
    }

    public func satisfiesActionConstraint(to successor: Self, reading query: _AuthoredCursor.Query) throws -> Bool {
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

    // MARK: Swaps

    /// Only the complete owner's proof covers its handlers, wires and claims together.
    public func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property> {
        guard let proof = Spec._valueSymmetry else { return .unknown }
        let facts = proof.facts(properties: Self.formalPropertyNames, swiftNames: Self.claimSwiftNames,
                                settings: try configuration.formalParameters())
        // A caller's address on a queue names a member's role as text.
        return .init(enums: facts.enums, texts: facts.texts?.union(Spec.members.map(\.role)))
    }

    // MARK: Reports

    /// Reuse the checked field tokens and declared queue names without constructing any members.
    @_documentation(visibility: internal)
    public static var _formalFieldNames: [String] {
        let own = Spec._ownerFieldNames
        if Spec._ownerRecord != nil { return own }
        let members = Spec.members
        var names = own.map { SystemFormalNames.variableName(role: "self", field: $0) }
        for member in members {
            names += member.machineType._formalFieldNames.map { SystemFormalNames.variableName(role: member.role, field: $0) }
        }
        names += Spec.wires.map { $0.queueField(in: members) }
        return names
    }

    /// Each box's fields under its role, and each queue as `_queue_role_effect`.
    public func formalProjection(of snapshot: SystemSnapshot) throws -> TLAStateProjection {
        try projection(of: snapshot, layout: .flat)
    }

    private static func ownerRecord(at snapshot: SystemSnapshot) throws -> TLARecord? {
        guard let project = Spec._ownerRecord else { return nil }
        let model = try modelForStep(at: snapshot)
        guard case .record(let record) = try project(model) else { throw SystemMachineError.memberMismatch }
        return record
    }

    func projection(of snapshot: SystemSnapshot, layout: SystemProjection) throws -> TLAStateProjection {
        try Self.project(snapshot, layout: layout, parts: Self.reportParts(snapshot))
    }

    typealias ReportParts = (states: [SystemMemberState], wires: [SystemWire<Spec>], queues: [Mailbox<TransitionEffectObservation>])

    static func reportParts(_ snapshot: SystemSnapshot?) -> ReportParts {
        guard let snapshot else { return ([], [], []) }
        let states = snapshot.members
        return (states, snapshot.owned == nil ? Self.wires(for: states) : [], snapshot.queues(for: states))
    }

    static func project(_ snapshot: SystemSnapshot, layout: SystemProjection,
                        parts: @autoclosure () -> ReportParts) throws -> TLAStateProjection {
        if let record = try Self.ownerRecord(at: snapshot) {
            return try TLAStateProjection(validating: record.fields.map { try layout.entry($0.name, value: $0.value) })
        }
        let members = Spec.members
        let model = try Self.modelForStep(at: snapshot)
        let own = try Spec._ownerProjection(model, exported: layout != .flat)
        var entries: [TLAStateProjection.Entry]
        switch layout {
        case .embedded:
            let position = Spec._ownerPosition
            let value = _LinkedFormal.record(own, position: position?.field, locals: Spec._ownerLocals)
            guard case .record(let record) = try embeddedPosition(value, position) else { throw SystemMachineError.memberMismatch }
            entries = try record.fields.map { try layout.entry($0.name, value: $0.value) }
        case .flat:
            entries = try own.entries.map {
                let name = SystemFormalNames.variableName(role: "self", field: $0.token.description)
                return try layout.entry(name, value: $0.value)
            }
        case .exported:
            entries = own.entries
        }
        let (states, bound, queues) = parts()
        for (index, member) in members.enumerated() {
            entries += try member.projection(states[index], layout)
        }
        guard queues.count == bound.count else { throw SystemMachineError.memberMismatch }
        // Binding expands each declaration into consecutive physical queues.
        // Consume them once, including zero queues for an empty copy family.
        var next = 0
        for (position, wire) in Spec.wires.enumerated() {
            let name = wire.queueField(in: members)
            guard let token = TLAStateProjection.Token(validating: name) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: name)
            }
            var copies: [TLAValue: TLAValue] = [:]
            var value = TLAValue.tuple([])
            while next < bound.count, bound[next].declaration == position {
                let messages = TLAValue.tuple(try queues[next].pending.map { try $0.formalValue })
                if let id = bound[next].copyValue { copies[id] = messages } else { value = messages }
                next += 1
            }
            entries.append(.init(token: token, value: wire.bind == nil ? value : .function(copies)))
        }
        return try TLAStateProjection(validating: entries)
    }

    public func describeForReport(_ snapshot: SystemSnapshot) throws -> String {
        try Self.describe(snapshot, prefix: "").joined(separator: " · ")
    }

    /// A bound holder's record includes its position and payload-only roles that have no member machine.
    private static func ownerFields(at snapshot: SystemSnapshot) throws -> [(name: String, value: String)]? {
        guard let record = try ownerRecord(at: snapshot) else { return nil }
        var result: [(name: String, value: String)] = []
        func visit(_ record: TLARecord, prefix: String) {
            for field in record.fields {
                let name = prefix + field.name
                if case .record(let child) = field.value, !child.fields.isEmpty {
                    visit(child, prefix: name + ".")
                } else {
                    result.append((name, field.value.description))
                }
            }
        }
        visit(record, prefix: "")
        return result
    }

    /// Each box's fields under its role (`phone.state`), then the messages waiting on each wire, oldest first
    /// (`phone.pairRequest waiting`), as an empty list when none waits.
    public func describeFieldsForReport(_ snapshot: SystemSnapshot) throws -> [(name: String, value: String)] {
        if let fields = try Self.ownerFields(at: snapshot) { return fields }
        let members = Spec.members
        var fields = try Spec._ownerFields(Self.modelForStep(at: snapshot)).map {
            (name: "self." + $0.name, value: $0.value)
        }
        let states = snapshot.members
        fields += try members.indices.flatMap { try members[$0].fields(states[$0]) }
        let queues = snapshot.queues
        for (position, wire) in Self.wires(for: states).enumerated() {
            let name = wire.path(in: members) + (wire.carried == nil ? ".outputs" : ".inputs")
            let waiting = try queues[position].pending.map { try wire.message($0, in: members).text }
            fields.append((name: name + " waiting", value: "[" + waiting.joined(separator: ", ") + "]"))
        }
        return fields
    }

    /// Each box's state and each waiting queue, under its path from the top model: `prefix` is the path of this
    /// system, with its dot.
    static func describe(_ snapshot: SystemSnapshot, prefix: String) throws -> [String] {
        if let fields = try ownerFields(at: snapshot) {
            return fields.map { "\(prefix)\($0.name): \($0.value)" }
        }
        let members = Spec.members
        var parts: [String] = []
        let fields = try Spec._ownerFields(modelForStep(at: snapshot))
        if !fields.isEmpty {
            parts.append(prefix + "self: " + fields.map { "\($0.name): \($0.value)" }.joined(separator: ", "))
        }
        let states = snapshot.members
        parts += try members.indices.flatMap { try members[$0].describe(states[$0], prefix) }
        let queues = snapshot.queues
        for (position, wire) in wires(for: states).enumerated() where !queues[position].pending.isEmpty {
            let messages = try queues[position].pending.map { try wire.message($0, in: members).text }
            parts.append(prefix + wire.path(in: members) + " waits: " + messages.joined(separator: ", "))
        }
        return parts
    }
}

extension SystemMachine where Spec.Configuration == EmptyModelConfiguration {
    /// Every combination of the boxes' initial states, with every queue empty.
    public static func _recordedInitial(_ saved: TLAStateProjection) throws -> Self? {
        try _recordedInitial(saved, configuration: .init())
    }

    public static func _recordedInitial(_ saved: TLAStateProjection, copies bounds: [String: Int]) throws -> Self? {
        try _recordedInitial(saved, configuration: .init(), copies: bounds)
    }

    public static func initialMachines() throws -> [Self] { try initialMachines(configuration: EmptyModelConfiguration()) }

    /// The starts of a check that bounds each dictionary member: see `initialMachines(configuration:copies:)`.
    public static func initialMachines(copies bounds: [String: Int]) throws -> [Self] {
        try initialMachines(configuration: EmptyModelConfiguration(), copies: bounds)
    }

    public static func makeMachine() throws -> Self { try makeMachine(configuration: EmptyModelConfiguration()) }
}

/// A system without a Configuration starts as a member with nothing from the model holding it.
extension SystemMachine: _ConfiguredStarts {
    public typealias Configuration = Spec.Configuration
}

extension SystemMachine: UnconfiguredSystemMemberMachine where Spec.Configuration == EmptyModelConfiguration {
    public static func _memberStarts(binding: SystemLinkReference.Start, checking: inout _FixedConfiguration?) throws -> [Self] {
        try _memberStarts(configuration: EmptyModelConfiguration(), binding: binding, checking: &checking)
    }
}

/// A nested holder exposes only its own inputs and outputs to its parent.
extension SystemMachine: SystemMemberMachine {
    /// This holder's own declarations have been read during its start assembly.
    public static var _firstFixedAssumption: String? { nil }

    @_documentation(visibility: internal)
    public func _reductionConfiguration() throws -> TLAStateProjection? { try configuration.formalParameters() }

    @_documentation(visibility: internal)
    public static var _inputNames: [String: String] {
        Dictionary(uniqueKeysWithValues: Spec._ownerInputs.values.map { ($0, $0) })
    }

    public typealias SystemModel = Spec.Model

    /// Whether a caller awaits an answer to `action`: an own action that returns a value, as its own machine says.
    public static func _hasReply(_ action: Action) -> Bool {
        Spec._ownAction(action).map(Spec._ownerReplies) ?? false
    }

    public typealias SystemEffects = Spec.SystemEffects

    /// A system's state holds no requests: the requests of its steps are their outputs.
    public func _systemStep() throws -> (member: Self, requests: [TransitionEffectObservation]) {
        (member: self, requests: [])
    }

    /// The dictionary members at every depth, each by its path from this model (`kitchen.cooks`) and the model of its
    /// copies, which `#check` bounds.
    public static var _systemCopyRoles: [(role: String, model: ObjectIdentifier)] {
        Spec.members.flatMap(\.copyRoles)
    }

    public func _visitSystemInside(_ number: Int, for selected: Action?, resuming cursor: _AuthoredCursor?,
                                   services: ServiceCalls?, room: () throws -> Bool,
                                   _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        try visitSite(number, on: row, for: selected, resuming: cursor, services: services, room: room, visit)
    }

    func visitSite(_ number: Int, on row: Row, for selected: Action?, resuming cursor: _AuthoredCursor? = nil,
                   services: ServiceCalls?, room: () throws -> Bool = { true }, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let pending = try collection(for: cursor)
        try visitBindings(row, selected: selected, room: room, inside: number, inputs: false,
                          resuming: pending == nil ? cursor : nil, qualified: true,
                          reuse: (pending as? OwnedSource<Spec>)?.turns, services: services,
                          fronts: pending as? LinkedSource<Spec>, visit)
    }

    public func _systemModel() throws -> Spec.Model {
        try _systemModel(reading: .observation)
    }

    func _systemModel(reading query: _AuthoredCursor.Query) throws -> Spec.Model {
        try Self.model(at: snapshot, reading: query)
    }

    /// Only a claim reads `isIdle`. Probing it here would take the member's turns again and
    /// attribute a failed turn to whichever input loaded the holder.
    public func _systemModelForStep() throws -> Spec.Model {
        try Self.modelForStep(at: snapshot)
    }

    static func modelForStep(at snapshot: SystemSnapshot) throws -> Spec.Model {
        try snapshot._model(as: Spec.Model.self)
    }

    /// Each box stored back from the struct; the queues stay. An own action of a model holding this one may change
    /// this model's state by calling one of this model's own actions.
    public func _systemStored(_ model: Spec.Model) throws -> Self {
        if snapshot.owned != nil {
            guard let value = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
            return Self(owned: value, configuration: snapshot.configuration)
        }
        let models = snapshot.installed
        return try restoring(NetworkOwner(model), members: Spec.store(model, into: models), from: models.members)
    }

    public static func _bindCaller<Caller>(_ model: inout Spec.Model, id: MemberID<Caller>) {
        Spec.bindCaller(&model, id: id)
    }

    public func _systemDescription(at path: String) throws -> [String] {
        try Self.describe(snapshot, prefix: path + ".")
    }
}

/// A report names flattened fields. The exported TLA+ instead declares one record per role
/// and a function from copy IDs to records for a family.
enum SystemProjection {
    case flat, exported, embedded

    func entry(_ role: String, value: TLAValue) throws -> TLAStateProjection.Entry {
        guard let token = TLAStateProjection.Token(validating: role) else {
            throw TLAStateProjectionDiagnostic.invalidKey(path: role)
        }
        return .init(token: token, value: value)
    }
}

extension StateMachine {
    package func exportedProjection(of snapshot: Identity) throws -> TLAStateProjection {
        if let system = self as? any ScheduledSystem, let state = snapshot as? SystemSnapshot {
            return try system.projection(of: state, layout: .exported)
        }
        return try formalProjection(of: snapshot)
    }
}

extension SystemMemberMachine {
    /// Keep a system's queues and nested records. Only the embedded own part
    /// uses the record spelling of a counter. Top-level projections keep the native layout.
    func exportedRecord() throws -> TLAValue {
        if let system = self as? any ScheduledSystem, let state = snapshot as? SystemSnapshot {
            return _LinkedFormal.record(try system.projection(of: state, layout: .embedded))
        }
        let position = Self._embeddedPosition
        let value = _LinkedFormal.record(try formalProjection(of: snapshot),
            position: position?.field, locals: Self._embeddedLocals)
        return try embeddedPosition(value, position)
    }
}

private func embeddedPosition(_ value: TLAValue, _ position: (field: String, constant: String?)?) throws -> TLAValue {
    guard let position, let label = position.constant else { return value }
    guard case .record(let record) = value, record.value(named: position.field) == nil else {
        throw SystemMachineError.memberMismatch
    }
    return .record(record.replacing(.string(label), for: position.field))
}
