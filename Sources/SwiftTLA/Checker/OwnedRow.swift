/// Checking enumerates the same operations that _ModelRun selects. Keep every
/// occurrence here. The public successor visitor projects distinct transitions.
extension SystemMachine {
    struct OwnedRow {
        var candidates: [Action] = []
        var steps: [Step] = []
        var failures: [Action: NativeMachineEvaluationError] = [:]
        var busy = false
        // Endpoint-only reports can name handlers only if all matching occurrences agree.
        var recorded: [(taken: [_AuthoredRequest], outputs: [TransitionEffectObservation])] = []
    }

    /// Build one row from one walk of the descriptor list. A selected external
    /// input may carry an app-supplied argument outside the finite check domain.
    func ownedRow<Root: _LinkedComposable>(
        _ root: Root, selected: Action? = nil, inside: Int? = nil, inputs: Bool = true,
        quiet: Bool = true, supplied: Bool = false, candidatesOnly: Bool = false, inputsOnly: Bool = false,
        includeStutters: Bool = false, recording arrival: Snapshot? = nil
    ) throws -> OwnedRow {
        var row = OwnedRow()
        var internalSteps: [Step] = []
        var internalActions: [Action] = []
        var selectedTurn = false

        func outcomes(_ action: Action, number: Int?, operation: (inout Root) throws -> Bool) throws -> [Step] {
            let results = try everyPick { () -> Result<Step, NativeMachineEvaluationError>? in
                var next = root
                let taken = arrival == nil ? nil : Locked<[_AuthoredRequest]>([])
                let (took, failure) = try _firstFailedAssert {
                    guard let taken else { return try operation(&next) }
                    return try _TakenOutputs.watching({ output, requester in
                        taken.withLock { $0.append(_AuthoredRequest(requester: requester, output: output)) }
                    }) { try operation(&next) }
                }
                if let failure { return .failure(failure) }
                guard took else { return nil }
                let observations = next._said.compactMap(Root._ownedObservation)
                precondition(observations.count == next._said.count, "Every public output must have an observation.")
                let after = Self(owned: next, configuration: snapshot.configuration)
                if let taken, after.snapshot == arrival {
                    row.recorded.append((taken.withLock { $0 }, observations))
                }
                return .success(Step(action: action, machine: after, outputs: observations, inside: number))
            }
            var moves: [Step] = []
            for result in results {
                switch result {
                case .success(let move): moves.append(move)
                case .failure(let failure):
                    if row.failures[action] == nil { row.failures[action] = failure }
                }
            }
            return moves
        }

        // Candidate inputs do not depend on scheduling. Enabled inputs still
        // wait for any moving turn that holds priority, even when we omit
        // those internal turns from the returned row.
        if !inputsOnly || (quiet && !candidatesOnly) {
            try root._turns { turn in
                guard let site = turn as? _OwnedTurn, let action = Root._ownedAction(turn) as? Action else {
                    throw SystemMachineError.memberMismatch
                }
                if let inside, inside != site.number { return }
                if !inputsOnly { internalActions.append(action) }
                let requested = !inputsOnly && (selected == nil || selected == action)
                if selected == action { selectedTurn = true }
                let holds = Root._holdsActions(turn)
                guard !candidatesOnly && (requested || (quiet && holds)) else { return }
                let taken = try outcomes(action, number: site.number) { try $0._take(turn, includeStutters: true) }
                // Observe the completed holder, after all handlers have consumed or forwarded outputs.
                // The raw relation includes silent bindings. Only moving bindings occupy a live turn.
                for step in taken {
                    let moves = SystemScheduling.isMove(changed: step.machine.snapshot != snapshot, said: !step.outputs.isEmpty)
                    if holds && moves { row.busy = true }
                    if requested && (moves || includeStutters) { internalSteps.append(step) }
                }
            }
        }
        if inputs && !selectedTurn {
            var candidates: [Root._Input] = []
            if supplied, let input = selected as? Root._Input {
                candidates.append(input)
            } else {
                try withIDPools { try root._visitLinkedInputs { candidates.append($0) } }
            }
            for input in candidates {
                guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
                row.candidates.append(action)
                if candidatesOnly || (quiet && row.busy) || (selected != nil && selected != action) { continue }
                let moves = try withIDPools { try outcomes(action, number: nil) { $0._apply(input) } }
                row.steps.append(contentsOf: moves)
            }
        }
        row.candidates.append(contentsOf: internalActions)
        row.steps.append(contentsOf: internalSteps)
        return row
    }
}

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
