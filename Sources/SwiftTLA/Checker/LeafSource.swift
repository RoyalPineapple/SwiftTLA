/// Each binding is a distinct action and its concrete arguments. The authored
/// domain removes duplicate arguments, never duplicate successful choice arms.
struct LeafSource<Machine: StateMachine>: CollectedEnabledness {
    enum Demand: Sendable {
        case first(Machine, TransitionEffectObservation?, ChoiceScript.Run)
        case answered(Bool)

        var enabled: Bool {
            switch self {
            case .first: true
            case .answered(let result): result
            }
        }
    }

    let machine: Machine
    let order: PendingOrder
    let bindings = Locked<[Machine.Action: Demand]>([:])

    static var required: Bool { (Machine.self as? any GeneratedModelMachine.Type)?._readsEnabledness == true }

    static func collecting(_ value: Machine) -> Self? {
        guard let source = _AuthoredEnabledness.owner as? Self,
              ChoicePicker.picking == nil, !_AuthoredAssertions.live,
              source.machine.snapshot == value.snapshot, source.machine.hasSameConfiguration(as: value) else { return nil }
        return source
    }
}

/// A delayed claim borrows the sealed row. A successful binding remains
/// enabled even when its only arrival was rejected by a constraint.
struct CompletedRow<Machine: StateMachine>: CollectedEnabledness {
    let order = PendingOrder.declared
    struct Endpoint: Sendable {
        let snapshot: Machine.Identity
        let actions: ArraySlice<Machine.Action>
        let omitted: Set<Machine.Action>
        let readiness: RowIdle?

        func enabled(_ action: Machine.Action) -> Bool {
            actions.contains(action) || omitted.contains(action)
        }
    }

    let source: Endpoint
    let destination: Endpoint?

    func endpoint(where matches: (Machine.Identity) -> Bool) -> Endpoint? {
        if matches(source.snapshot) { return source }
        if let destination, matches(destination.snapshot) { return destination }
        return nil
    }

    func observation(at value: Machine.Identity) -> RowIdle? {
        endpoint { $0 == value }?.readiness
    }
}

/// A suspended row resumes the odometer. A recorded physical occurrence
/// runs exactly one attempt. Neither cursor belongs to the model's identity.
@_documentation(visibility: internal)
public struct _AuthoredCursor {
    @usableFromInline let script: ChoiceScript
    @usableFromInline var replay: ChoiceScript? { script.expectedSizes == nil ? nil : script }
    private enum Found: Error { case first }

    public static func enabled<Machine: StateMachine>(
        on machine: Machine, for action: Machine.Action,
        _ produce: ((Machine, TransitionEffectObservation?) throws -> Void) throws -> Void
    ) throws -> Bool {
        if let row = _AuthoredEnabledness.owner as? CompletedRow<Machine> {
            guard let observed = row.endpoint(where: { $0 == machine.snapshot }) else { throw ExplorationError.configurationMismatch }
            return observed.enabled(action)
        }
        let source = LeafSource.collecting(machine)
        if let answer = source?.bindings.withLock({ $0[action]?.enabled }) { return answer }
        do {
            try produce { next, reply in
                if let source {
                    guard let script = ChoiceScript.current else { throw ExplorationError.configurationMismatch }
                    let run = script.run.withLock { $0 }
                    source.bindings.withLock { $0[action] = .first(next, reply, run) }
                }
                throw Found.first
            }
            source?.bindings.withLock { $0[action] = .answered(false) }
            return false
        } catch Found.first {
            return true
        }
    }

    public static func visit<Machine: StateMachine>(
        on machine: Machine, for action: Machine.Action, selected: Bool, resuming cursor: Self?,
        _ produce: (_AuthoredCursor?, (Machine, TransitionEffectObservation?) throws -> Void) throws -> Void,
        _ visit: (Machine, TransitionEffectObservation?) throws -> Void
    ) throws {
        try withoutActuallyEscaping(visit) { visit in
            if let cursor { return try produce(cursor, visit) }
            guard let source = LeafSource.collecting(machine), !selected || source.order == .sampled else {
                return try produce(nil, visit)
            }
            if let demand = source.bindings.withLock({ $0[action] }) {
                switch demand {
                case .answered(false): return
                case .answered(true): throw ExplorationError.configurationMismatch
                case .first(let next, let reply, let run):
                    source.bindings.withLock { $0[action] = .answered(true) }
                    let script = ChoiceScript()
                    script.run.withLock { $0 = run }
                    try ChoiceScript.$current.withValue(script) { try visit(next, reply) }
                    if script.advance() { try produce(Self(script: script), visit) }
                }
            } else {
                var enabled = false
                try produce(nil) { next, reply in
                    if !enabled {
                        enabled = true
                        source.bindings.withLock { $0[action] = .answered(true) }
                    }
                    try visit(next, reply)
                }
                if !enabled { source.bindings.withLock { $0[action] = .answered(false) } }
            }
        }
    }
}
