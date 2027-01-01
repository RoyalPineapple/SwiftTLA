/// Each binding is a distinct action and its concrete arguments. The authored
/// domain removes duplicate arguments, never duplicate successful choice arms.
struct LeafSource<Machine: StateMachine>: CollectedEnabledness {
    struct Demand: Sendable {
        var enabled = false
        var consumed = false
        var successes: [(Machine, TransitionEffectObservation?, ChoiceScript.Run)] = []
        var failures: [_AuthoredAssertions.AssertionPlace] = []
        // A stopped producer leaves the last attempted script, including
        // a rejected arm. An exhausted producer leaves no continuation.
        var continuation: ChoiceScript.Run?
    }

    enum Question: Sendable {
        case enabled
        case failed(AuthoredBranchLocation?)

        func matches(_ first: _AuthoredAssertions.AssertionPlace) -> Bool {
            guard case .failed(let site) = self else { return false }
            return site?.locates(file: first.file, line: first.line, column: first.column) ?? true
        }
    }

    private enum Next: Sendable {
        case start, resume(ChoiceScript.Run), answer(Bool)
    }

    let machine: Machine
    let order: PendingOrder
    var retaining = true
    var enclosing: OwnedProcess<Machine.Action>?
    var multipleMatches: Locked<Bool>?
    let bindings = Locked<[Machine.Action: Demand]>([:])

    static var required: Bool { (Machine.self as? any GeneratedModelMachine.Type)?._needsPendingSource == true }

    /// Only the requested action runs. A success answers enabledness, while a
    /// rejected choice can answer an assertion even when it yields no state.
    func answer(_ question: Question, for action: Machine.Action, refusals: RefusalReasons? = nil,
                _ produce: (_AuthoredCursor?, (Machine, TransitionEffectObservation?, ChoiceScript) throws -> Void) throws -> Void) throws -> Bool {
        let next: Next = bindings.withLock { bindings in
            guard let previous = bindings[action] else {
                bindings[action] = Demand()
                return .start
            }
            switch question {
            case .enabled where previous.enabled: return .answer(true)
            case .failed where previous.failures.contains(where: question.matches): return .answer(true)
            default: break
            }
            if let run = previous.continuation { return .resume(run) }
            return .answer(false)
        }
        let script = ChoiceScript(refusals: refusals, reading: .owned(self), multipleMatches: multipleMatches)
        switch next {
        case .answer(let result): return result
        case .start: break
        case .resume(let run):
            script.run.withLock { $0 = run }
            bindings.withLock { $0[action]?.continuation = nil }
            guard script.advance() else { return false }
        }
        let cursor = _AuthoredCursor(inspecting: script) { first in
            bindings.withLock { $0[action]?.failures.append(first) }
            if question.matches(first) { throw _AuthoredCursor.Found.first }
        }
        do {
            try produce(cursor) { result, reply, _ in
                let run = script.run.withLock { $0 }
                bindings.withLock {
                    $0[action]?.enabled = true
                    if retaining { $0[action]?.successes.append((result, reply, run)) }
                }
                if case .enabled = question { throw _AuthoredCursor.Found.first }
            }
            return false
        } catch _AuthoredCursor.Found.first {
            let run = script.run.withLock { $0 }
            bindings.withLock { $0[action]?.continuation = run }
            return true
        } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
            // Asking about the step ran it, and it failed another way, such as an assert no claim knows: the failure
            // is the step's, and the check names its action, as it does when it takes the step.
            throw MachineActionEvaluationFailure(action: action, reason: reason)
        }
    }

    static func collecting(_ value: Machine, in binding: _AuthoredEnabledness.Binding?) -> Self? {
        binding?.matching(Self.self) {
            $0.machine.snapshot == value.snapshot && $0.machine.hasSameConfiguration(as: value)
        }
    }
}

/// Equal siblings have distinct physical paths within a completed row.
struct ProjectedRole: Hashable, Sendable {
    let row: Int
    var boxes: [Int] = []
}

/// A delayed claim borrows the sealed row. A successful binding remains
/// enabled even when its only arrival was rejected by a constraint.
struct CompletedRow<Machine: StateMachine>: CollectedEnabledness {
    let order = PendingOrder.declared
    struct Endpoint: Sendable {
        let snapshot: Machine.Identity
        let readiness: RowIdle?
        private enum Bindings: Sendable {
            case row(ArraySlice<Machine.Action>, Set<Machine.Action>)
            case member(Machine, PendingSource<Machine>?, @Sendable (Machine.Action) -> Bool?)
        }
        private let bindings: Bindings
        private let demands: PendingMembers<ProjectedRole>
        private let path: ProjectedRole

        init(snapshot: Machine.Identity, actions: ArraySlice<Machine.Action>, omitted: Set<Machine.Action>, readiness: RowIdle?,
             demands: PendingMembers<ProjectedRole> = .init(), row: Int = 0) {
            self.demands = demands
            path = ProjectedRole(row: row)
            self.snapshot = snapshot
            self.readiness = readiness
            bindings = .row(actions, omitted)
        }

        init<Parent: StateMachine>(_ child: Machine, readiness: RowIdle?, parent: CompletedRow<Parent>.Endpoint,
                                   box: Int, pending: PendingSource<Machine>?,
                                   lift: @escaping @Sendable (Machine.Action) -> Parent.Action) {
            snapshot = child.snapshot
            self.readiness = readiness
            demands = parent.demands
            var role = parent.path
            role.boxes.append(box)
            path = role
            bindings = .member(child, pending) { parent.enabled(lift($0)) }
        }

        // A private input is a local question, not a refusal inferred from
        // its absence in the enclosing row. Borrow the same demand on repeats.
        func enabled(_ action: Machine.Action, memberSite: () -> Int? = { nil }) -> Bool? {
            switch bindings {
            case .row(let actions, let omitted): return actions.contains(action) || omitted.contains(action)
            case .member(_, _, let answer):
                // An absent site was hidden by the enclosing room guard. Only
                // an actual local attempt can answer this process question.
                if case .carried(let sites) = readiness, let site = memberSite() { return sites[site] }
                return Machine._isInput(action) ? nil : answer(action)
            }
        }

        func network<Spec: SystemSpecification>(for machine: SystemSnapshot<Spec>) throws -> LinkedSource<Spec>
        where Machine == SystemSnapshot<Spec> {
            let demand = try local ?? pending(for: machine)
            return try machine.requireLinkedSource(reading: demand.query)
        }

        private func pending(for machine: Machine) throws -> PendingSource<Machine> {
            let pending = try demands.source(machine, at: path)
            guard pending.machine.snapshot == snapshot else { throw ReadinessError.sourceSnapshotMismatch }
            guard pending.machine.hasSameConfiguration(as: machine) else { throw ExplorationError.configurationMismatch }
            return pending
        }

        // Only a network with an unfinished idle observation can still
        // consume the first successful arm while draining this leaf.
        var leaf: LeafSource<Machine>? {
            get throws {
                guard var source = try local?.leaf else { return nil }
                if case .member(_, nil, _) = bindings { source.retaining = false }
                return source
            }
        }

        var local: PendingSource<Machine>? {
            get throws {
                guard case .member(let child, let shared, _) = bindings else { return nil }
                return try shared ?? pending(for: child)
            }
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
        case application(ChoicePicker?)
        case selecting(ChoicePicker?)
        case collecting(any CollectedEnabledness)
        case probe(checked: Bool)
        case resuming(ChoiceScript)
        case inspecting(ChoiceScript, @Sendable (_AuthoredAssertions.AssertionPlace) throws -> Void)
    }

    private let source: Source
    public let refusals: RefusalReasons?

    private init(_ source: Source, refusals: RefusalReasons?) {
        self.source = source
        self.refusals = refusals
    }

    init(script: ChoiceScript) { self.init(.resuming(script), refusals: script.refusals) }

    init(collecting evidence: any CollectedEnabledness) { self.init(.collecting(evidence), refusals: nil) }

    var collection: (any CollectedEnabledness)? {
        if case .collecting(let pending) = source { return pending }
        return nil
    }

    init(resuming selection: Self?, refusals: RefusalReasons) {
        self.init(selection?.source ?? .probe(checked: true), refusals: refusals)
    }

    /// A read that discards the turn still observes assertion failures.
    static let readiness = Self(.probe(checked: true), refusals: nil)

    /// Only the run driver receives the committed picker. Observers run outside
    /// the attempted choice and cannot consume the next draw.
    init(picking picker: ChoicePicker?, refusals: RefusalReasons? = nil) {
        self.init(.application(picker), refusals: refusals)
    }

    /// Selecting a checked outcome retains assertion guards. Only a live send
    /// runs with application assertion semantics.
    init(selecting picker: ChoicePicker?) { self.init(.selecting(picker), refusals: nil) }

    public static func random() -> Self { Self(selecting: _applicationPicker()) }

    public static func random(using generator: inout some RandomNumberGenerator) -> Self {
        Self(selecting: ChoicePicker(using: &generator))
    }

    @usableFromInline var picker: ChoicePicker? {
        switch source {
        case .application(let picker), .selecting(let picker): picker
        case .collecting, .resuming, .inspecting, .probe: nil
        }
    }

    @usableFromInline var requiresUniqueChoice: Bool {
        switch source {
        case .application(nil), .selecting(nil): true
        default: false
        }
    }

    public struct Query: Sendable {
        let binding: _AuthoredEnabledness.Binding?
        private let assertions: _AuthoredAssertions?
        public let refusals: RefusalReasons?
        private let authored: Bool

        init(binding: _AuthoredEnabledness.Binding?, assertions: _AuthoredAssertions? = nil,
             refusals: RefusalReasons? = nil, authored: Bool = false, multipleMatches: Locked<Bool>? = nil) {
            self.multipleMatches = multipleMatches
            self.binding = binding
            self.assertions = assertions
            self.refusals = refusals
            self.authored = authored
        }

        public static let observation = Self(binding: nil)

        public static func authored(choices: ChoiceScript?, assertions: _AuthoredAssertions?) -> Self {
            Self(binding: choices?.observation, assertions: assertions, refusals: choices?.refusals, authored: true,
                 multipleMatches: choices?.multipleMatches)
        }

        public var _choices: ChoiceScript? { binding.map { ChoiceScript(reading: $0, multipleMatches: multipleMatches) } }

        /// The authored predicate is nonthrowing. Preserve a checked failure
        /// until the enclosing attempt drains its first assertion.
        public func answer(_ evaluate: () throws -> Bool) -> Bool {
            do {
                return try evaluate()
            } catch {
                // The step asked about fails with its own reason, named for its action or bare.
                let reason = (error as? any _ActionEvaluationFailure)?.evaluationReason ?? error as? NativeMachineEvaluationError
                guard let assertions, let failure = reason, case .assertionFailed = failure else {
                    preconditionFailure("isEnabled(_:) failed: \(error)")
                }
                assertions.record(.failure(failure))
                return false
            }
        }

        let multipleMatches: Locked<Bool>?

        var probe: _AuthoredCursor? {
            guard authored else { return nil }
            if let multipleMatches {
                return _AuthoredCursor(script: ChoiceScript(refusals: refusals, multipleMatches: multipleMatches))
            }
            return _AuthoredCursor(.probe(checked: assertions != nil || binding != nil), refusals: refusals)
        }
    }

    /// A nested question has its own diagnostic record if its caller is
    /// collecting assertions. Otherwise assert still stops at the authored line.
    @usableFromInline
    static func assertions(for cursor: Self?, sites: [AuthoredBranchLocation]?, effects: Bool = false) -> _AuthoredAssertions? {
        switch cursor?.source {
        case .application, .probe(false): return nil
        case .collecting, .probe(true), .resuming, .inspecting, .selecting, nil:
            return _AuthoredAssertions(sites: sites, effects: effects && cursor?.carriesReceipt != false)
        }
    }

    /// An application or a standalone predicate doesn't publish evidence.
    /// A suspended producer and its replay both own the physical turn.
    var carriesReceipt: Bool {
        switch source {
        case .application, .selecting, .probe: false
        case .collecting, .resuming, .inspecting: true
        }
    }

    /// A handler continues its sender's script. It must not start a second
    /// replay or collect the sender's pending occurrence a second time.
    var handler: Self? {
        switch source {
        case .application, .probe: self
        case .selecting: Self(.probe(checked: true), refusals: refusals)
        case .collecting, .resuming, .inspecting: nil
        }
    }

    @usableFromInline var script: ChoiceScript? {
        switch source {
        case .resuming(let script), .inspecting(let script, _): return script
        case .collecting, .application, .selecting, .probe: return nil
        }
    }

    @usableFromInline var replay: ChoiceScript? { script?.expectedSizes == nil ? nil : script }

    fileprivate enum Found: Error { case first }

    func rejected(_ first: _AuthoredAssertions.AssertionPlace) throws {
        if case .inspecting(_, let reject) = source { try reject(first) }
    }

    fileprivate init(inspecting script: ChoiceScript,
                     reject: @escaping @Sendable (_AuthoredAssertions.AssertionPlace) throws -> Void) {
        self.init(.inspecting(script, reject), refusals: script.refusals)
    }

    /// A standalone invariant read shares observations for its own duration,
    /// without keeping successors. Admission already has a pending source.
    public static func checkingTurns<Machine: StateMachine>(on machine: Machine, reading query: Query) -> Query {
        if query.binding != nil { return query }
        return Query(binding: .owned(LeafSource(machine: machine, order: .declared, retaining: false)))
    }

    public static func holds<Machine: StateMachine>(
        at site: AuthoredBranchLocation?, on machine: Machine, for action: Machine.Action, query: Query,
        _ produce: (Machine.Action, Self?, (Machine, TransitionEffectObservation?, ChoiceScript) throws -> Void) throws -> Void
    ) throws -> Bool {
        guard let source = LeafSource.collecting(machine, in: query.binding) else { throw ReadinessError.missingAssertionSource }
        if let enclosing = source.enclosing {
            return try !enclosing.failed(action, OwnedAssertion(owner: ObjectIdentifier(Machine.self), site: site))
        }
        return try !source.answer(.failed(site), for: action) { cursor, accept in
            try withoutActuallyEscaping(accept) { try produce(action, cursor, $0) }
        }
    }

    public static func enabled<Machine: StateMachine>(
        on machine: Machine, for action: Machine.Action, query: Query = .observation, memberSite: () -> Int? = { nil },
        _ produce: (Self?, (Machine, TransitionEffectObservation?, ChoiceScript) throws -> Void) throws -> Void
    ) throws -> Bool {
        if let row = query.binding?.owner as? CompletedRow<Machine> {
            guard let observed = row.endpoint(where: { $0 == machine.snapshot }) else { throw ReadinessError.missingRowEndpoint }
            if let answer = observed.enabled(action, memberSite: memberSite) { return answer }
            if let source = try observed.leaf {
                return try source.answer(.enabled, for: action, refusals: query.refusals, produce)
            }
        }
        if let source = LeafSource.collecting(machine, in: query.binding) {
            return try source.answer(.enabled, for: action, refusals: query.refusals, produce)
        }
        do {
            try produce(query.probe) { _, _, _ in throw Found.first }
            return false
        } catch Found.first {
            return true
        }
    }

    public static func visit<Machine: StateMachine>(
        on machine: Machine, for action: Machine.Action, selected: Bool, resuming cursor: Self?,
        _ produce: (_AuthoredCursor?, (Machine, TransitionEffectObservation?, ChoiceScript) throws -> Void) throws -> Void,
        _ visit: (Machine, TransitionEffectObservation?, ChoiceScript) throws -> Void
    ) throws {
        try withoutActuallyEscaping(visit) { visit in
            guard let pending = cursor?.collection else { return try produce(cursor, visit) }
            guard let source = pending as? LeafSource<Machine> else { throw ReadinessError.wrongSourceType }
            guard source.machine.snapshot == machine.snapshot else { throw ReadinessError.sourceSnapshotMismatch }
            guard source.machine.hasSameConfiguration(as: machine) else { throw ExplorationError.configurationMismatch }
            if selected && source.order == .declared { return try produce(nil, visit) }
            let prior = source.bindings.withLock { bindings in
                let prior = bindings[action]
                bindings[action] = .init(enabled: prior?.enabled ?? false, consumed: true, failures: prior?.failures ?? [])
                return prior
            }
            var enabled = prior?.enabled ?? false
            func deliver(_ next: Machine, _ reply: TransitionEffectObservation?, _ script: ChoiceScript) throws {
                if !enabled {
                    enabled = true
                    source.bindings.withLock { $0[action]?.enabled = true }
                }
                try visit(next, reply, script)
            }
            // A member or excluded arrival can be inspected before its
            // invariants. Preserve the first failed site of each rejected arm.
            func remaining(_ script: ChoiceScript) throws {
                let inspecting = Self(inspecting: script) { first in
                    source.bindings.withLock { $0[action]?.failures.append(first) }
                }
                try produce(inspecting, deliver)
            }
            let script = ChoiceScript(reading: .owned(source), multipleMatches: source.multipleMatches)
            guard let prior else { return try remaining(script) }
            guard !prior.consumed else {
                if enabled { throw ReadinessError.bindingAlreadyConsumed }
                return
            }
            for (next, reply, run) in prior.successes {
                script.run.withLock { $0 = run }
                try visit(next, reply, script)
            }
            guard let run = prior.continuation else { return }
            script.run.withLock { $0 = run }
            if script.advance() { try remaining(script) }
        }
        // Keep the action through every choice, including faults after an earlier yield.
        if !selected { CheckBreadcrumbs.current?.finishedAction(on: Machine.self) }
    }
}
