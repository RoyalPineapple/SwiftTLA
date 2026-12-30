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
        guard ChoicePicker.picking == nil else { return nil }
        return _AuthoredEnabledness.matching(Self.self) {
            $0.machine.snapshot == value.snapshot && $0.machine.hasSameConfiguration(as: value)
        }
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

/// A suspended row resumes the odometer. A recorded occurrence runs exactly
/// one attempt. An application starts a fresh attempt at each binding, even
/// when it requires a single outcome and has no picker.
@_documentation(visibility: internal)
public struct _AuthoredCursor: Sendable {
    private enum Source: Sendable {
        case application
        case probe
        case resuming(ChoiceScript)
    }

    private let source: Source
    private init(_ source: Source) { self.source = source }
    init(script: ChoiceScript) { source = .resuming(script) }

    static let application = Self(.application)
    public enum Query: Sendable {
        case observation
        case authored
    }

    /// A nested question has its own diagnostic record if its caller is
    /// collecting assertions. Otherwise assert still stops at the authored line.
    @usableFromInline
    static func assertions(for cursor: Self?, sites: [AuthoredBranchLocation]?) -> _AuthoredAssertions? {
        switch cursor?.source {
        case .application: return nil
        case .probe: return _AuthoredAssertions.current.map { _ in _AuthoredAssertions(sites: sites) }
        case .resuming, nil: return _AuthoredAssertions(sites: sites)
        }
    }

    @usableFromInline var isApplication: Bool {
        if case .application = source { return true }
        return false
    }

    @usableFromInline var script: ChoiceScript? {
        if case .resuming(let script) = source { return script }
        return nil
    }

    @usableFromInline var replay: ChoiceScript? { script?.expectedSizes == nil ? nil : script }

    private enum Found: Error { case first }

    public static func enabled<Machine: StateMachine>(
        on machine: Machine, for action: Machine.Action, query: Query = .observation,
        _ produce: (Self?, (Machine, TransitionEffectObservation?) throws -> Void) throws -> Void
    ) throws -> Bool {
        if let row = _AuthoredEnabledness.owner as? CompletedRow<Machine> {
            guard let observed = row.endpoint(where: { $0 == machine.snapshot }) else { throw ExplorationError.configurationMismatch }
            return observed.enabled(action)
        }
        let source = LeafSource.collecting(machine)
        if let answer = source?.bindings.withLock({ $0[action]?.enabled }) { return answer }
        func accept(_ next: Machine, _ reply: TransitionEffectObservation?) throws {
            if let source {
                guard let script = ChoiceScript.current else { throw ExplorationError.configurationMismatch }
                let run = script.run.withLock { $0 }
                source.bindings.withLock { $0[action] = .first(next, reply, run) }
            }
            throw Found.first
        }
        do {
            // Search the queried binding independently. Neither the strict
            // single-outcome rule nor a live draw belongs to this question.
            try withoutPicking {
                try ChoiceScript.$current.withValue(nil) {
                    let nested = source == nil && query == .authored
                    try produce(nested ? Self(.probe) : nil, accept)
                }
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
