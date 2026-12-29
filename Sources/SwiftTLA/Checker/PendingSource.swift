/// The frontier owns only evidence demanded before the source was admitted.
/// A skipped arrival drops its demand with the local entry. The checker removes
/// an admitted entry from the queue before consuming its occurrences.
struct PendingSource<Machine: StateMachine> {
    let machine: Machine
    private let binding: _AuthoredEnabledness.Binding?

    init(_ machine: Machine) {
        self.machine = machine
        binding = (machine as? any CollectingOwner)?.enablednessBinding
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

private protocol CollectingOwner {
    var enablednessBinding: _AuthoredEnabledness.Binding? { get }
}

protocol CollectedEnabledness: Sendable {}

/// A concrete source, never its VIEW representative. The same synchronous
/// binding answers getter demands and resumes the turn producer at expansion.
struct OwnedSource<Spec: SystemSpecification>: CollectedEnabledness {
    let machine: SystemMachine<Spec>
    let turns = OwnedReadinessReuse<Spec>()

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
struct LinkedSource<Spec: SystemSpecification>: LinkedIdleSource {
    typealias Machine = SystemMachine<Spec>
    let machine: Machine
    let demand = Locked((prior: Demand?.none, requested: false, idle: Bool?.none))

    func requestIdle() { demand.withLock { $0.requested = true } }
    var observedIdle: Bool? { demand.withLock { $0.idle } }

    struct Demand: Sendable {
        let recording = _TakenOutputs.recording
        private var entries: [(MachineOutcome<Machine>, ChoiceScript.Run?)?] = []
        var fronts: [(Int, Machine.Front)] = []
        var idle = false

        mutating func record(_ event: MachineOutcome<Machine>) {
            entries.append((event, ChoiceScript.current?.run.withLock { $0 }))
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

    func take() -> (prior: Demand?, requested: Bool) {
        demand.withLock { state in
            defer { state.prior = nil }
            return (state.prior?.recording == _TakenOutputs.recording ? state.prior : nil, state.requested)
        }
    }
}

extension SystemMachine: CollectingOwner {
    fileprivate var enablednessBinding: _AuthoredEnabledness.Binding? {
        guard snapshot.owned != nil else { return .owned(LinkedSource(machine: self)) }
        return .owned(OwnedSource(machine: self))
    }

    /// An authored guard uses its actual entry value. A standalone call
    /// has no frontier entry and leaves no evidence behind.
    @_documentation(visibility: internal)
    public static func _ownedEnabled(_ action: Action, on model: Spec.Model) throws -> Bool {
        guard let root = model as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
        let configuration = Spec._refinementConfiguration(of: model)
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
