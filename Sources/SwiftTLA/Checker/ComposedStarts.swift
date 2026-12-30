extension SystemSnapshot {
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
        let sizes = snapshot.settings.pools.sizes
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
              Self._systemCopyRoles.allSatisfy({ snapshot.settings.pools.sizes[$0.model] != nil }) else { return nil }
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
              Self._systemCopyRoles.allSatisfy({ snapshot.settings.pools.sizes[$0.model] != nil }) else { return nil }
        var result = try Spec._recordedOwnerAction(call, pools: snapshot.settings.pools)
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
}

extension SystemSnapshot where Spec.Configuration == EmptyModelConfiguration {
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
extension SystemSnapshot: _ConfiguredStarts {
    public typealias Configuration = Spec.Configuration
}

extension SystemSnapshot: UnconfiguredSystemMemberMachine where Spec.Configuration == EmptyModelConfiguration {
    public static func _memberStarts(binding: SystemLinkReference.Start, checking: inout _FixedConfiguration?) throws -> [Self] {
        try _memberStarts(configuration: EmptyModelConfiguration(), binding: binding, checking: &checking)
    }
}
