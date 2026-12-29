private extension RecordedTurn {
    // Snapshot mismatches have a separate diagnostic. Equal snapshots alone
    // cannot identify the occurrence, especially on a stuttering edge.
    func matchesOccurrence(_ other: Self) -> Bool {
        call == other.call && configuration == other.configuration && inside == other.inside
            && choice == other.choice && events == other.events && emitted == other.emitted && reply == other.reply
    }
}

/// A replay starts at the checked initial state, even when the model declares several.
package struct SystemReplay<Spec: SystemSpecification>: Sendable {
    package typealias Machine = SystemMachine<Spec>
    package let start: Machine
    let turns: [RecordedTurn]
    let cycleStart: Int?
    /// The claim the trace fails, or nil for a trace that ends in a stop.
    let property: Spec.Property?

    /// Reuse the checked roots, including their installed children, frames and copy bounds.
    /// Two distinct concrete starts with the same recording cannot authenticate one another.
    package init(initial: [Machine], turns: [RecordedTurn], cycleStart: Int?, property: Spec.Property?) throws {
        guard let first = turns.first, first.call == nil else { throw CounterexampleReplayError.malformedTrace(step: 0) }
        guard let root = initial.first else { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
        guard try first.configuration == root.configuration.formalParameters().entries.map(RecordedTurn.Field.init) else {
            throw CounterexampleReplayError.configurationMismatch(step: 0)
        }
        var matched: Machine?
        for candidate in initial {
            guard candidate.hasSameConfiguration(as: root), candidate.copyBounds == root.copyBounds else {
                throw CounterexampleReplayError.configurationMismatch(step: 0)
            }
            guard try candidate._recordedTurn(nil, from: nil, to: candidate.snapshot) == first else { continue }
            if let matched, matched.snapshot != candidate.snapshot { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
            matched = candidate
        }
        guard let start = matched else { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
        if let cycleStart, !(0..<(turns.count - 1)).contains(cycleStart) {
            throw CounterexampleReplayError.malformedTrace(step: 0)
        }
        self.start = start
        self.turns = turns
        self.cycleStart = cycleStart
        self.property = property
    }

    private func action(on machine: Machine, at index: Int) throws -> Spec.Action? {
        guard let call = turns[index].call else {
            guard let cycleStart, index > cycleStart else { throw CounterexampleReplayError.malformedTrace(step: index) }
            return nil
        }
        let matches = try Set(machine.actionCandidates().filter { try machine.formalCall(for: $0) == call })
        guard let selected = matches.first else { throw CounterexampleReplayError.disabledAction(step: index) }
        guard matches.count == 1 else { throw CounterexampleReplayError.ambiguousAction(step: index) }
        return selected
    }

    /// Execute the recorded choice once in replay. Compare the actual consumed
    /// outputs of that attempt, including indistinguishable destination states.
    private func take(_ machine: inout Machine, _ action: Spec.Action, _ index: Int) throws -> RecordedTurn {
        let expected = turns[index]
        // An owned visit records a script even when it makes no choices.
        // Losing it must never turn exact replay into sibling enumeration.
        guard machine.snapshot.owned == nil || expected.choice != nil else {
            throw CounterexampleReplayError.turnMismatch(step: index)
        }
        var chosen: MachineStep<Machine>?
        var actual: RecordedTurn?
        if let choice = expected.choice, choice.inside != expected.inside {
            throw CounterexampleReplayError.turnMismatch(step: index)
        }
        do {
            try machine.replayOccurrence(action, choice: expected.choice, recording: true) { step in
                guard let receipt = step.receipt, receipt.choice == expected.choice,
                      let turn = try machine._recordedTurn(action, from: machine.snapshot,
                                                           to: step.successor.snapshot, receipt: receipt),
                      turn.matchesOccurrence(expected) else { throw CounterexampleReplayError.turnMismatch(step: index) }
                guard chosen == nil else { throw CounterexampleReplayError.ambiguousAction(step: index) }
                chosen = step
                actual = turn
                return true
            }
        } catch RecordedChoiceError.mismatch {
            throw CounterexampleReplayError.turnMismatch(step: index)
        }
        guard let chosen, let actual else { throw CounterexampleReplayError.turnMismatch(step: index) }
        for request in chosen.outputs { _ = try Machine._liveOutput(request) }
        machine = chosen.successor
        return actual
    }

    package func run(_ machine: inout Machine) throws {
        var path: [Machine.Identity] = []
        var selected: RecordedTurn?
        let last = turns.count - 1
        try machine.replaySteps(configuration: start, count: turns.count, hasCommand: { $0 > 0 },
                                action: action, applying: { target, input, index in
            selected = try take(&target, input, index)
        }) { current, before, action, index in
            defer { selected = nil }
            let actual: RecordedTurn
            if let selected {
                actual = selected
            } else if let turn = try current._recordedTurn(action, from: before, to: current.snapshot),
                      turn.matchesOccurrence(turns[index]) {
                actual = turn
            } else {
                throw CounterexampleReplayError.turnMismatch(step: index)
            }
            path.append(current.snapshot)
            return actual.state == turns[index].state
        }
        if let cycleStart, path[cycleStart] != machine.snapshot {
            throw CounterexampleReplayError.snapshotMismatch(step: last)
        }
        guard let property else {
            guard cycleStart == nil else { throw CounterexampleReplayError.findingMismatch(step: last) }
            // Match Explore's stop probe. Even a silent physical occurrence
            // refutes a stop, before any later binding can fail.
            var found = false
            do {
                try machine.visitOutcomes(for: nil) { outcome in
                    guard case .step = outcome else { return true }
                    found = true
                    return false
                }
            } catch let failure as MachineActionEvaluationFailure<Spec.Action> {
                throw failure.reason
            }
            guard try machine._isStopped(hasSuccessor: found) else {
                throw CounterexampleReplayError.findingMismatch(step: last)
            }
            return
        }
        if let formula = try start._temporalBindings(checking: [property])[property] {
            guard try violates(formula, on: path) else { throw CounterexampleReplayError.findingMismatch(step: last) }
        } else if Machine.reachabilityProperties.contains(property) {
            guard cycleStart == nil, try machine.matchedReachabilityProperties(checking: [property]).contains(property)
            else { throw CounterexampleReplayError.findingMismatch(step: last) }
        } else {
            guard cycleStart == nil,
                  try machine.violatedInvariants(checking: [property], atLevel: turns.count).contains(property) else {
                throw CounterexampleReplayError.findingMismatch(step: last)
            }
        }
    }

    /// Check the formula on this path only. Positions distinguish repeated visits to a state.
    /// Require progress along the recorded edges so implicit stuttering cannot replace the loop.
    /// The original check supplies the fairness verdict for the recorded schedule.
    private func violates(_ formula: TemporalCondition<_TemporalPredicate<SystemSnapshot>>,
                          on path: [SystemSnapshot]) throws -> Bool {
        let count = cycleStart == nil ? path.count : path.count - 1
        var edges = [Int: [GraphEdge<Int, Int>]]()
        for index in 0..<count {
            guard let next = index + 1 < count ? index + 1 : cycleStart else { break }
            edges[index] = [.init(source: index, action: index, target: next)]
        }
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: Set(0..<count), transitions: edges,
            fairness: [(scope: 0, isStrong: false)], matches: { _, _ in true }, changes: { _, _, _ in true },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let indexed = formula.map { predicate -> _TemporalPredicate<Int> in
            predicate.project { (path[$0], path[$1]) }
        }
        return try checker.evaluate(bound: indexed, initialStates: [0], checkSafetyPrefixes: cycleStart == nil,
                                   renderScope: { _ in "recorded step" }).report.status == .violated
    }
}
