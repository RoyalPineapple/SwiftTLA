/// Checking enumerates the same operations that _ModelRun selects. Keep every
/// occurrence here. The public successor visitor projects distinct transitions.
extension SystemMachine {
    /// One authored ENABLED test on the supplied entry state. Keep a successful
    /// silent binding. Neither application picks, replay receipts nor output
    /// observers may escape the surrounding operation through this probe.
    @_documentation(visibility: internal)
    public func _ownedEnabled(_ action: Action) throws -> Bool {
        guard let root = snapshot.owned else { throw SystemMachineError.memberMismatch }
        do {
            return try ChoiceScript.$selected.withValue(nil) {
                try _TakenOutputs.$observer.withValue(nil) {
                    var witness = false
                    try visitOwned(root.value, selected: action, quiet: false) { event in
                        guard case .step = event else { return true }
                        witness = true
                        return false
                    }
                    return witness
                }
            }
        } catch let failure as MachineActionEvaluationFailure<Action> {
            throw failure.reason
        }
    }

    func ownedCandidates<Root: _LinkedComposable>(_ root: Root, inputsOnly: Bool) throws -> [Action] {
        var result: [Action] = []
        try visitOwned(root, selected: nil, candidatesOnly: true, inputsOnly: inputsOnly) { event in
            if case .attempt(let action) = event { result.append(action) }
            return true
        }
        return result
    }

    /// The scheduler needs the result of holding sites before it can admit inputs.
    /// When both groups are requested, the current roster determines which
    /// group goes first. A family or a collection can have no held bindings.
    func visitOwned<Root: _LinkedComposable>(
        _ root: Root, selected: Action?, inside: Int? = nil, inputs: Bool = true,
        quiet: Bool = true, supplied: Bool = false, qualified: Bool = false,
        candidatesOnly: Bool = false, inputsOnly: Bool = false,
        recording arrival: Snapshot? = nil,
        recorded: ([_AuthoredRequest], [TransitionEffectObservation]) -> Void = { _, _ in },
        _ visit: (MachineOutcome<Self>) throws -> Bool
    ) throws {
        let inputOnly = inputsOnly || (selected.map(Self._isInput) == true)
        let offerInputs = inputs && (selected == nil || inputOnly)
        let replay = ChoiceScript.current == nil ? ChoiceScript.selected : nil
        var busy = false
        func yield(_ event: MachineOutcome<Self>) throws {
            if try !visit(event) { throw EndOfRow.stop }
        }

        func outcomes(_ action: Action, number: Int?, holds: Bool, requested: Bool,
                      operation: (inout Root) throws -> Bool) throws {
            let selectedScript = requested ? replay : nil
            try selectedScript?.beginRecordedAttempt()
            let script = selectedScript ?? ChoiceScript()
            try ChoiceScript.$current.withValue(script) {
                try ChoicePicker.$current.withValue(ChoicePicker.never) {
                    repeat {
                        if requested { try yield(.attempt(action)) }
                        var next = root
                        let taken = arrival == nil ? nil : Locked<[_AuthoredRequest]>([])
                        let took: Bool
                        do {
                            let (accepted, failure) = try _firstFailedAssert {
                                guard let taken else { return try operation(&next) }
                                return try _TakenOutputs.watching({ output, requester in
                                    taken.withLock { $0.append(_AuthoredRequest(requester: requester, output: output)) }
                                }) { try operation(&next) }
                            }
                            if let failure { throw failure }
                            took = accepted
                        } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                            throw MachineActionEvaluationFailure(action: action, reason: reason)
                        }
                        guard took else { continue }
                        let observations = next._said.compactMap(Root._ownedObservation)
                        precondition(observations.count == next._said.count, "Missing public output observation")
                        let after = Self(owned: next, configuration: snapshot.configuration)
                        let moves = number == nil || SystemScheduling.isMove(
                            changed: after.snapshot != snapshot, said: !observations.isEmpty)
                        if holds && moves {
                            busy = true
                            if inputOnly { throw EndOfRow.stop }
                        }
                        guard requested else { continue }
                        if let taken, after.snapshot == arrival { recorded(taken.withLock { $0 }, observations) }
                        try selectedScript?.verifyRecordedAttempt()
                        try yield(.step(.init(action: action, successor: after, inside: number, outputs: observations, visible: moves)))
                    } while script.advance()
                }
            }
        }

        func outside() throws {
            guard offerInputs, candidatesOnly || !quiet || !busy else { return }
            func input(_ input: Root._Input) throws {
                guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
                guard selected == nil || selected == action else { return }
                if candidatesOnly { try yield(.attempt(action)); return }
                try outcomes(action, number: nil, holds: false, requested: true) { $0._apply(input) }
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
                guard let site = turn as? _OwnedTurn, let action = Root._ownedAction(turn) as? Action else {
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
                try outcomes(action, number: site.number, holds: holds, requested: requested) {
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

extension SystemMachine {
    /// A live observation needs just one enabled binding per turn. An explicit
    /// idle query also checks the remaining alternatives for faults. Neither
    /// observation needs successor snapshots, effect projections or action labels.
    static func ownedReadiness<Root: _LinkedComposable>(_ root: Root, exhaustive: Bool) throws -> _OwnedReadiness {
        var enabled: [_OwnedTurn] = []
        try root._turns { turn in
            guard let site = turn as? _OwnedTurn else { throw SystemMachineError.memberMismatch }
            var ready = false
            var failure: NativeMachineEvaluationError?
            _ = try firstBinding {
                var copy = root
                let (took, error) = try _firstFailedAssert { try copy._take(turn, includeStutters: true) }
                if let error, failure == nil { failure = error }
                if took { ready = true }
                return !exhaustive && (ready || failure != nil)
            }
            if let failure { throw failure }
            if ready { enabled.append(site) }
        }
        return _OwnedReadiness(turns: enabled)
    }
}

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
