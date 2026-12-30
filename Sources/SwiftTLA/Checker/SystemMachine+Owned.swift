extension SystemSpecification where Configuration == EmptyModelConfiguration {
    public static func _refinementConfiguration(of _: Model) -> Configuration { .init() }
}

extension SystemSnapshot {
    /// A projected fairness condition reads the two actual roots of a system edge.
    @_documentation(visibility: internal)
    public func _model<Model>(as _: Model.Type) throws -> Model {
        guard let model = owner.value as? Model else { throw SystemMachineError.memberMismatch }
        return model
    }
}

extension SystemMachine {
    init(owned value: any _LinkedComposable, configuration: SystemConfiguration) {
        // Events live until the turn publishes. A restored business value
        // never carries an earlier publication into its next action.
        var stored = value
        stored._drainOwnedOutputs()
        let storage = WireStorage(leases: LinkedLeases(), configuration: configuration)
        snapshot = SystemSnapshot(Spec.self, owner: NetworkOwner(stored), transport: storage)
    }

    /// The absence of an owned root is a property of the declaration. An error
    /// building a supported root must propagate, never retry via network startup.
    static func ownedStarts(configuration: Spec.Configuration, pools: MemberIDPools,
                            checking: inout _FixedConfiguration?) throws -> [Self]? {
        guard !Spec._hasLinkedMembers else { return nil }
        let starts = try Spec._ownedInitialValues(configuration: configuration, checking: &checking)
        let carried = SystemConfiguration(value: configuration, pools: pools)
        return try starts.map { start in
            guard let value = start as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
            return Self(owned: value, configuration: carried)
        }
    }

    public static func _ownedProjection(_ model: Spec.Model, binding: SystemLinkReference.Start) throws -> Self {
        guard requiredLinks == binding.supplied else { throw SystemMachineError.unresolvedLink(Spec.name) }
        let configuration = SystemConfiguration(value: Spec._refinementConfiguration(of: model), pools: binding.pools)
        if !Spec._hasLinkedMembers {
            guard let value = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
            return Self(owned: value, configuration: configuration)
        }

        // A newly inserted copy has already run its own initializer. Bind
        // those exact values and empty endpoints without enumerating starts.
        let context = SystemModels(members: [], configuration: configuration, supplied: Spec._bindings)
        let members = try Self.installingDrivers(in: Spec.store(model, into: context), from: nil)
        return try Self(loading: SystemModels(members: members, configuration: configuration, owner: NetworkOwner(model)))
    }
}

extension SystemMemberMachine where SystemModel == Self {
    public func _systemModel() throws -> Self { self }
    public func _hasDeliveryRoom(_: Action) -> Bool { true }
    public func _systemStored(_ model: Self) throws -> Self { model }

    // Leaf values already carry their process controls. The emitter supplies the
    // witnesses that additionally capture or drain a step's ordered outputs.
    public static func _ownedProjection(_ model: Self, binding _: SystemLinkReference.Start) throws -> Self { model }
}

extension _LinkedComposable {
    mutating func _drainOwnedOutputs() { _said.removeAll(keepingCapacity: true) }
}
