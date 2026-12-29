/// The value is the whole owned tree. Member machines are projected only for
/// consumers of the older reporting and linked-member interfaces.
struct OwnedRoot: Hashable, Sendable {
    let value: any _LinkedComposable
    let report: @Sendable (any _LinkedComposable, SystemConfiguration) throws -> [SystemMemberState]

    func matches<Model: _HeldFields>(_ model: Model) -> Bool {
        guard let stored = value as? Model else { return false }
        return _HeldKey(stored) == _HeldKey(model)
    }

    static func == (left: Self, right: Self) -> Bool { left.matches(right.value) }

    func hash(into hasher: inout Hasher) {
        func combine<Model: _HeldFields>(_ model: Model) { hasher.combine(_HeldKey(model)) }
        combine(value)
    }
}

extension SystemSnapshot {
    /// A projected fairness condition reads the two actual roots of a system edge.
    @_documentation(visibility: internal)
    public func _model<Model>(as _: Model.Type) throws -> Model {
        guard let model = (owned?.value as? Model) ?? (owner?.value as? Model) else { throw SystemMachineError.memberMismatch }
        return model
    }
}

extension SystemMachine {
    init(owned value: any _LinkedComposable, configuration: SystemConfiguration) {
        // Events live until the turn publishes. A restored business value
        // never carries an earlier publication into its next action.
        var stored = value
        stored._drainOwnedOutputs()
        let root = OwnedRoot(value: stored) { value, configuration in
            guard let model = value as? Spec.Model else { throw SystemMachineError.memberMismatch }
            return try Spec.store(model, into: SystemModels(members: [], configuration: configuration))
        }
        snapshot = SystemSnapshot(owned: root, configuration: configuration)
    }

    /// The absence of an owned root is a property of the declaration. An error
    /// building a supported root must propagate, never retry via network startup.
    static func ownedStarts(configuration: Spec.Configuration, pools: MemberIDPools,
                            checking: inout _FixedConfiguration?) throws -> [Self]? {
        guard !Spec._hasLinkedMembers else { return nil }
        guard let author = Spec.Model.self as? any _LinkedComposable.Type, author._holdsTurnState else {
            throw SystemMachineError.memberMismatch
        }
        let starts = try Spec._ownedInitialValues(configuration: configuration, checking: &checking)
        let carried = SystemConfiguration(value: configuration, pools: pools)
        return try starts.map { start in
            guard let value = start as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
            return Self(owned: value, configuration: carried)
        }
    }

    public static func _ownedProjection(_ model: Spec.Model) throws -> Self {
        let configuration = SystemConfiguration(value: Spec._refinementConfiguration(of: model),
                                                pools: SystemLinkReference.enclosing?.pools ?? MemberIDPools())
        if !Spec._hasLinkedMembers {
            guard let value = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
            return Self(owned: value, configuration: configuration)
        }

        // A newly inserted copy has already run its own initializer. Bind
        // those exact values and empty endpoints without enumerating starts.
        guard Set(Spec._requirements) == SystemLinkReference.supplied else {
            throw SystemMachineError.unresolvedLink(Spec.name)
        }
        let context = SystemModels(members: [], configuration: configuration, supplied: Spec._bindings)
        let members = try Spec.store(model, into: context)
        let owner = try Spec.updatedOwner(NetworkOwner(model), members, configuration)
        let queues = Self.wires(for: members).map { Mailbox<TransitionEffectObservation>(capacity: $0.capacity) }
        return Self(members: members, queues: queues, configuration: configuration, owner: owner)
    }
}

extension SystemMemberMachine where SystemModel == Self {
    public func _systemModel() throws -> Self { self }
    public func _systemStored(_ model: Self) throws -> Self { model }
}

extension SystemMemberMachine where Self: _HeldMachine, SystemModel == Self {
    // Leaf values already carry their process controls. The emitter supplies the
    // witnesses that additionally capture or drain a step's ordered outputs.
    public static func _ownedProjection(_ model: Self) throws -> Self { model }
}

extension _LinkedComposable {
    mutating func _drainOwnedOutputs() { _said.removeAll(keepingCapacity: true) }
}
