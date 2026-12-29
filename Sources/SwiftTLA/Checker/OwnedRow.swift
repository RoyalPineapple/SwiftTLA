/// One concrete source, including its configuration and private control. Only
/// a demand for a particular site creates a prefix. Never use a projected key.
final class OwnedReadinessReuse<Spec: SystemSpecification>: Sendable {
    fileprivate enum Site: Hashable, Sendable {
        case turn(_OwnedTurn)
        case input(Spec.Action, ordinal: Int)
    }

    fileprivate struct Success: Sendable {
        let attempt: Int
        let value: any _LinkedComposable
        let reply: TransitionEffectObservation?
        let run: ChoiceScript.Run
        let taken: [HandlerInvocation]?
    }

    fileprivate struct Prefix: Sendable {
        var attempts = 0
        var successes: [Success?] = []
        var exhausted = false
    }

    fileprivate enum Entry: Sendable {
        case pending(Prefix)
        case consumed(Bool)
    }

    fileprivate let sites = Locked<[Site: Entry]>([:])

    fileprivate func save(_ prefix: Prefix, at site: Site) {
        sites.withLock { $0[site] = .pending(prefix) }
    }

    func discard() {
        sites.withLock { $0.removeAll() }
    }
}

/// Checking enumerates the same operations that _ModelRun selects. Keep every
/// occurrence here. The public successor visitor projects distinct transitions.
extension SystemMachine {
    func ownedCandidates<Root: _LinkedComposable>(_ root: Root, inputsOnly: Bool) throws -> [Action] {
        var result: [Action] = []
        try visitOwned(root, selected: nil, candidatesOnly: true, inputsOnly: inputsOnly) { event in
            if case .attempt(let action) = event { result.append(action) }
            return true
        }
        return result
    }

    /// A live read needs one witness per site. An explicit idle check must also
    /// demand the remaining alternatives for faults, even after a silent success.
    func observeOwned<Root: _LinkedComposable>(
        _ root: Root, exhaustive: Bool, reuse: OwnedReadinessReuse<Spec>? = nil
    ) throws -> _OwnedReadiness {
        var enabled: [_OwnedTurn] = []
        try visitOwned(root, selected: nil, inputs: false, quiet: false, reuse: reuse,
                       exhaustive: exhaustive, enabled: { if let site = $0 { enabled.append(site) } }) { _ in true }
        return _OwnedReadiness(turns: enabled)
    }

    /// ENABLED asks for raw success before priority or movement filtering.
    func hasOwnedBinding<Root: _LinkedComposable>(
        _ root: Root, selected action: Action, inside: Int? = nil, reuse: OwnedReadinessReuse<Spec>? = nil
    ) throws -> Bool {
        var found = false
        try visitOwned(root, selected: action, inside: inside, quiet: false, reuse: reuse,
                       enabled: { _ in found = true }) { _ in true }
        return found
    }

    /// The scheduler needs the result of holding sites before it can admit inputs.
    /// When both groups are requested, the current roster determines which
    /// group goes first. A family or a collection can have no held bindings.
    func visitOwned<Root: _LinkedComposable>(
        _ root: Root, selected: Action?, inside: Int? = nil, inputs: Bool = true,
        quiet: Bool = true, supplied: Bool = false, qualified: Bool = false,
        candidatesOnly: Bool = false, inputsOnly: Bool = false,
        reuse: OwnedReadinessReuse<Spec>? = nil, consuming: Bool = false,
        exhaustive: Bool = false, enabled: ((_OwnedTurn?) -> Void)? = nil, services: ServiceCalls? = nil,
        _ visit: (MachineOutcome<Self>) throws -> Bool
    ) throws {
        let inputOnly = inputsOnly || (selected.map(Self._isInput) == true)
        let offerInputs = inputs && (selected == nil || inputOnly)
        typealias Reuse = OwnedReadinessReuse<Spec>
        let replay = enabled == nil && ChoiceScript.current == nil ? ChoiceScript.selected : nil
        let shared: Reuse? = reuse.flatMap { source in
            guard ChoiceScript.selected == nil, !supplied,
                  ChoicePicker.current?.picks != true, _TakenOutputs.observer == nil else { return nil }
            return source
        }
        defer {
            if consuming && selected == nil && inside == nil && inputs && !inputsOnly && !candidatesOnly {
                shared?.discard()
            }
        }
        let reporting = _TakenOutputs.recording
        var busy = false
        func yield(_ event: MachineOutcome<Self>) throws {
            if try !visit(event) { throw EndOfRow.stop }
        }

        func outcomes(_ action: Action?, turn: _OwnedTurn? = nil, ordinal: Int = 0,
                      holds: Bool, requested: Bool, operation: (inout Root) throws -> Bool) throws {
            let number = turn?.number
            let key = turn.map(Reuse.Site.turn) ?? action.map { Reuse.Site.input($0, ordinal: ordinal) }
            let selectedScript = requested ? replay : nil
            let bind = requested && services?.gateway != nil ? Root._bindServices : nil
            try selectedScript?.beginRecordedAttempt()
            let script = selectedScript ?? ChoiceScript()
            var ready = false

            func observe() throws {
                if !ready { enabled?(turn) }
                if selected != nil { throw EndOfRow.stop }
            }

            func attempt() throws {
                if requested, enabled == nil, let action { try yield(.attempt(action)) }
            }

            func deliver(_ next: Root, reply: TransitionEffectObservation?, taken: [HandlerInvocation]?) throws {
                guard let action else { throw SystemMachineError.memberMismatch }
                let observations = next._said.compactMap(Root._ownedObservation)
                precondition(observations.count == next._said.count, "Missing public output observation")
                let after = Self(owned: next, configuration: snapshot.configuration)
                let moves = number == nil || SystemScheduling.isMove(
                    changed: after.snapshot != snapshot, said: !observations.isEmpty)
                if holds && moves {
                    busy = true
                    if inputOnly { throw EndOfRow.stop }
                }
                guard requested else { return }
                try selectedScript?.verifyRecordedAttempt()
                var step = MachineStep<Self>(action: action, successor: after, inside: number, outputs: observations, reply: reply, visible: moves)
                if let taken {
                    step.receipt = TurnReceipt(taken: taken, inside: number, outputs: observations, reply: reply)
                }
                try yield(.step(step))
            }

            try ChoiceScript.$current.withValue(script) {
                try ChoicePicker.$current.withValue(ChoicePicker.never) {
                    var prefix = Reuse.Prefix()
                    if let shared, let key {
                        if enabled != nil, let answer = shared.sites.withLock({ entries -> Bool? in
                            switch entries[key] {
                            case .consumed(let result): return result
                            case .pending(let prior) where prior.exhausted || !exhaustive: return !prior.successes.isEmpty
                            default: return nil
                            }
                        }) {
                            if answer { try observe() }
                            return
                        }
                        // Move the prefix out before calling a consumer. A move
                        // guard may itself ask raw enabledness of an earlier site.
                        prefix = shared.sites.withLock { entries in
                            guard case .pending(let prior) = entries.removeValue(forKey: key) else { return .init() }
                            return prior
                        }
                    }
                    if enabled != nil {
                        if let last = prefix.successes.last, let witness = last {
                            try observe()
                            ready = true
                            script.run.withLock { $0 = witness.run }
                        }
                    } else if prefix.attempts > 0 {
                        // Only the demanded prefix is retained. Release each
                        // successful candidate as its ordered slot is consumed.
                        var attempts = 0
                        for index in prefix.successes.indices {
                            guard let hit = prefix.successes[index], let next = hit.value as? Root else {
                                throw SystemMachineError.memberMismatch
                            }
                            prefix.successes[index] = nil
                            while attempts < hit.attempt {
                                try attempt()
                                attempts += 1
                            }
                            script.run.withLock { $0 = hit.run }
                            if !ready, let key { shared?.sites.withLock { $0[key] = .consumed(true) } }
                            ready = true
                            try deliver(next, reply: hit.reply, taken: hit.taken)
                        }
                        while attempts < prefix.attempts {
                            try attempt()
                            attempts += 1
                        }
                        if prefix.exhausted {
                            if !ready, let key { shared?.sites.withLock { $0[key] = .consumed(false) } }
                            return
                        }
                        prefix = .init()
                    }
                    // Restore the successful run for the receipt first. Only
                    // carry into the next arm when the consumer asks to resume.
                    let collecting = shared != nil && enabled != nil && key != nil
                    if !ready || script.advance() {
                        repeat {
                            try attempt()
                            if collecting { prefix.attempts += 1 }
                            var next = root
                            try bind?(&next, services)
                            var reply: TransitionEffectObservation?
                            let taken = reporting ? Locked(_TakenOutputs.Capture()) : nil
                            let took: Bool
                            do {
                                let (accepted, failure) = try _firstFailedAssert {
                                    try _TakenOutputs.capture(in: taken) {
                                        if let action, turn == nil, Self._hasReply(action) {
                                            guard let own = Spec._ownAction(action), var model = next as? Spec.Model else {
                                                throw SystemMachineError.memberMismatch
                                            }
                                            do {
                                                reply = try Spec.perform(own, on: &model)
                                            } catch let refusal as Refusal {
                                                RefusalReasons.noteIfCollecting(refusal)
                                                return false
                                            }
                                            guard let result = model as? Root, reply != nil else {
                                                throw SystemMachineError.memberMismatch
                                            }
                                            next = result
                                            return true
                                        }
                                        return try operation(&next)
                                    }
                                }
                                if let failure { throw failure }
                                took = accepted
                            } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                                guard let action else { throw reason }
                                throw MachineActionEvaluationFailure(action: action, reason: reason)
                            }
                            guard took else { continue }
                            try bind?(&next, nil)
                            if enabled != nil {
                                if collecting {
                                    let run = script.run.withLock { $0 }
                                    let handlers = taken?.withLock { $0.taken }
                                    prefix.successes.append(.init(attempt: prefix.attempts, value: next, reply: reply, run: run, taken: handlers))
                                }
                                if !exhaustive {
                                    if let shared, let key { shared.save(prefix, at: key) }
                                    try observe()
                                    return
                                }
                                ready = true
                                continue
                            }
                            if !ready, let shared, let key { shared.sites.withLock { $0[key] = .consumed(true) } }
                            ready = true
                            try deliver(next, reply: reply, taken: taken?.withLock { $0.taken })
                        } while script.advance()
                    }
                    if let shared, let key {
                        if collecting {
                            prefix.exhausted = true
                            shared.save(prefix, at: key)
                        } else if !ready {
                            shared.sites.withLock { $0[key] = .consumed(false) }
                        }
                    }
                    if ready, let enabled { enabled(turn) }
                }
            }
        }

        func outside() throws {
            guard offerInputs, candidatesOnly || !quiet || !busy else { return }
            var ordinal = 0
            func input(_ input: Root._Input) throws {
                // A selected input visits the same declaration-order roster
                // as expansion. Even equal actions can occupy different slots.
                defer { if shared != nil { ordinal += 1 } }
                guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
                guard selected == nil || selected == action else { return }
                if candidatesOnly { try yield(.attempt(action)); return }
                try outcomes(action, ordinal: ordinal, holds: false, requested: true) { $0._apply(input) }
            }
            try withIDPools {
                if supplied, let value = selected as? Root._Input { try input(value) } else { try root._visitLinkedInputs(input) }
            }
        }

        do {
            // Own sites precede holding sites in the generated roster. Read its
            // last descriptor before trying any binding. Only mixed, dynamic
            // rows need to materialize the roster used by the live scheduler.
            let orderMatters = offerInputs && !inputOnly && !candidatesOnly && quiet
            let turns = orderMatters ? Root._fixedTurns ?? TurnRoster(root, fixed: nil).turns : nil
            let first = candidatesOnly || !quiet || (orderMatters && turns?.last.map(Root._holdsActions) != true)
            if first { try outside() }
            if inputOnly && first { return }
            func inspect(_ turn: Root._Turn) throws {
                guard let site = turn as? _OwnedTurn else { throw SystemMachineError.memberMismatch }
                // Idle is a question about the raw operation. Its role may
                // have no public action and live reads need no step report.
                if enabled != nil && selected == nil {
                    try outcomes(nil, turn: site, holds: false, requested: true) {
                        try $0._take(turn, includeStutters: true)
                    }
                    return
                }
                guard let action = Root._ownedAction(turn) as? Action else {
                    throw SystemMachineError.memberMismatch
                }
                guard inside == nil || inside == site.number else { return }
                let requested = !inputOnly && (selected == nil || selected == action)
                if candidatesOnly {
                    if requested { try yield(.attempt(action)) }
                    return
                }
                let holds = quiet && Root._holdsActions(turn)
                guard requested || (offerInputs && holds) else { return }
                if let replay, requested && !qualified && replay.expectedSite != site.number { return }
                try outcomes(action, turn: site, holds: holds, requested: requested) {
                    try $0._take(turn, includeStutters: true)
                }
            }
            if let turns {
                for turn in turns { try inspect(turn) }
            } else {
                try root._turns(inspect)
            }
            if !first { try outside() }
        } catch EndOfRow.stop {}
    }
}

private enum EndOfRow: Error { case stop }

/// One observation of the root. Give each child only the enabled turns below
/// its role and copy ID. A silent enabled turn counts for idle, unlike busy.
@_documentation(visibility: internal)
public struct _OwnedReadiness {
    let turns: [_OwnedTurn]

    public var isIdle: Bool {
        SystemScheduling.isIdle(length: [], enabled: turns.map(\.number), membersIdle: true)
    }

    public func observe<Member: _LinkedComposable>(_ child: inout Member, box: Int) where Member._Turn == _OwnedTurn {
        observe(&child, box: box, copy: nil)
    }

    private func observe<Member: _LinkedComposable>(_ child: inout Member, box: Int, copy: Int?)
    where Member._Turn == _OwnedTurn {
        let nested = turns.compactMap { turn in
            turn.box == box && turn.copy == copy ? turn.inner.first : nil
        }
        child._observeOwned(Self(turns: nested))
    }

    public func observeCopies<Member: _LinkedComposable>(_ copies: inout [MemberID<Member>: Member], box: Int)
    where Member._Turn == _OwnedTurn {
        for id in copies.keys {
            observe(&copies[id]!, box: box, copy: id.number)
        }
    }

    // Only holders have an isIdle observation.
    public func observe<Member>(_: inout Member, box _: Int) {}
    public func observeCopies<Member>(_: inout [MemberID<Member>: Member], box _: Int) {}
}
