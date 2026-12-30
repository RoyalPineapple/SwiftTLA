/// The first point where a recorded counterexample cannot be reproduced.
public enum CounterexampleReplayError: Error, Sendable, CustomStringConvertible {
    case malformedTrace(step: Int)
    case findingMismatch(step: Int)
    case turnMismatch(step: Int)
    case configurationMismatch(step: Int)
    case snapshotMismatch(step: Int)
    case disabledAction(step: Int)
    case ambiguousAction(step: Int)
    case sendFailed(step: Int, reason: any Error)
    case branchEvidenceMismatch(step: Int)

    public var description: String {
        switch self {
        case .findingMismatch(let step): "The recorded violation did not recur at step \(step)."
        case .turnMismatch(let step): "The recorded move or message order differs at step \(step)."
        case .malformedTrace(let step): "The counterexample has an invalid action at step \(step)."
        case .configurationMismatch(let step): "The machine configuration differs at step \(step)."
        case .snapshotMismatch(let step): "The complete execution snapshot differs at step \(step)."
        case .disabledAction(let step): "The recorded action is disabled at step \(step)."
        case .ambiguousAction(let step): "The action at step \(step) has several distinct successors. Public step cannot choose the recorded one."
        case .sendFailed(let step, let reason): "Dispatch failed at step \(step) with \(reason)."
        case .branchEvidenceMismatch(let step): "The checking run's recorded yields disagree with its recorded arm at step \(step)."
        }
    }
}

/// Strict dispatch of a recorded action, including process turns.
public protocol PublicDispatchMachine: GeneratedModelMachine {
    /// One step as a check takes it: several outcomes throw `GeneratedMachineError.ambiguousAction`.
    mutating func _step(_ action: Action) throws
}

extension StateMachine {
    /// ReplayControl checks the start and each recorded arrival. A lasso can request a stutter,
    /// which has a trace entry but leaves the machine alone during dispatch.
    @discardableResult
    package mutating func replaySteps(
        configuration: Self, count: Int, hasCommand: (Int) -> Bool, branch: (Int) -> Bool? = { _ in nil },
        action: (Self, Int) throws -> Action?, applying apply: (inout Self, Action, Int) throws -> Void,
        matches: (Self, Identity?, Action?, Int) throws -> Bool
    ) throws -> Int {
        var control = try ReplayControl.makeMachine(configuration: .init(traceCount: count))
        var dispatchFailure: (any Error)?
        var before: Identity?
        var next: Action?
        while control.phase != .done {
            let state = control
            let index = state.step
            switch state.phase {
            case .shape:
                if index > 0 { try Task.checkCancellation() }
                try control._step(.answerShape(hasAction: hasCommand(index)))
            case .branch:
                let evidence = branch(index)
                try control._step(.answerBranch(hasEvidence: evidence != nil, matchesArm: evidence == true))
            case .dispatch:
                before = snapshot
                do {
                    next = try action(self, index)
                    if let next { try applyReplayAction(next, to: &self, step: index, applying: apply) }
                } catch {
                    dispatchFailure = error
                }
                try control._step(.answerDispatch(succeeded: dispatchFailure == nil))
            case .configuration:
                try control._step(.answerConfiguration(matches: hasSameConfiguration(as: configuration)))
            case .snapshot:
                try control._step(.answerSnapshot(matches: try matches(self, before, next, index)))
            case .done:
                break
            }
        }
        let result = control
        switch result.verdict {
        case .malformed: throw CounterexampleReplayError.malformedTrace(step: result.step)
        case .branchMismatch: throw CounterexampleReplayError.branchEvidenceMismatch(step: result.step)
        case .dispatchFailure:
            guard let dispatchFailure else { throw ExplorationError.configurationMismatch }
            throw dispatchFailure
        case .configurationMismatch: throw CounterexampleReplayError.configurationMismatch(step: result.step)
        case .snapshotMismatch: throw CounterexampleReplayError.snapshotMismatch(step: result.step)
        case .pending: throw ExplorationError.configurationMismatch
        case .succeeded: return result.dispatched
        }
    }
}

private func applyReplayAction<Machine: StateMachine>(
    _ action: Machine.Action, to machine: inout Machine, step: Int,
    applying apply: (inout Machine, Machine.Action, Int) throws -> Void
) throws {
    do {
        try apply(&machine, action, step)
    } catch let error as CounterexampleReplayError {
        throw error
    } catch GeneratedMachineError.noMatchingSuccessor {
        throw CounterexampleReplayError.disabledAction(step: step)
    } catch GeneratedMachineError.ambiguousAction {
        throw CounterexampleReplayError.ambiguousAction(step: step)
    } catch let cancellation as CancellationError {
        throw cancellation
    } catch {
        throw CounterexampleReplayError.sendFailed(step: step, reason: error)
    }
}

extension StateMachine {
    /// Replay asks the checking producer for a physical occurrence, including
    /// silent turns. It must not consume application replies or random draws.
    package func replayOccurrence(_ action: Action, choice: RecordedChoice?, recording: Bool,
                                  _ accept: (MachineStep<Self>) throws -> Bool) throws {
        func visit(_ cursor: _AuthoredCursor?) throws {
            try visitOutcomes(for: action, resuming: cursor) { event in
                guard case .step(let step) = event else { return true }
                guard step.action == action else { throw RecordedChoiceError.mismatch }
                if let cursor {
                    guard let replay = cursor.replay, step.inside == replay.expectedSite,
                          replay.run.withLock({ $0.attempt == .delivered }) else {
                        throw RecordedChoiceError.mismatch
                    }
                }
                return try accept(step)
            }
        }
        func execute() throws {
            guard let choice else { return try visit(nil) }
            try withRecordedChoice(choice) { try visit($0) }
        }
        if recording { try TurnReceipt.recording(execute) } else { try execute() }
    }
}

/// A script selects one physical attempt, which may follow refused choices.
/// Bind it when admission commits the slot, before the next visit can change it.
struct ChoiceReceipt: Sendable {
    let slot: Int
    let visit: Int
    let ordinal: Int
    let script: RecordedChoice
}

/// One replay cursor per reported path. No queued states or identity lookup.
struct ConcreteReplay<Machine: StateMachine> {
    private var current: Machine?

    init() {}

    init(_ root: Machine) throws {
        current = root
    }

    mutating func confirm(from before: Machine.Identity, action: Machine.Action,
                          target: Machine.Identity, ordinal: Int, choice: ChoiceReceipt?,
                          at occurrence: (slot: Int, visit: Int)? = nil, receipt: TurnReceipt? = nil) throws -> Bool {
        guard let source = current, source.snapshot == before, ordinal > 0 else { return false }
        if let choice {
            guard let occurrence, occurrence.slot > 0, occurrence.visit >= ordinal,
                  choice.slot == occurrence.slot, choice.visit == occurrence.visit,
                  choice.ordinal == ordinal else { return false }
        }
        var successor: Machine?
        // A selected visitor delivers only the bound occurrence. Unscripted
        // moves still count successful callbacks of this action from one.
        var index = choice?.ordinal ?? 1
        try source.replayOccurrence(action, choice: choice?.script, recording: receipt != nil) { step in
            guard index == ordinal else {
                index += 1
                return true
            }
            if let receipt, step.recordedReceipt() != receipt { return false }
            successor = step.successor
            return false
        }
        guard let successor, successor.hasSameConfiguration(as: source), successor.snapshot == target else { return false }
        current = successor
        return true
    }
}

private extension RecordedTurn {
    // Snapshot mismatches have a separate diagnostic. Equal snapshots alone
    // cannot identify the occurrence, especially on a stuttering edge.
    func matchesOccurrence(_ other: Self) -> Bool {
        call == other.call && configuration == other.configuration && inside == other.inside
            && choice == other.choice && events == other.events && emitted == other.emitted && reply == other.reply
    }
}

extension SystemMachine {
    /// Match the recorded root against the actual checked starts, including their installed
    /// children, frames and copy bounds. Different concrete roots cannot share a recording.
    package static func replayStart(in initial: [Self], matching turn: RecordedTurn?) throws -> Self {
        guard let first = turn, first.call == nil else { throw CounterexampleReplayError.malformedTrace(step: 0) }
        guard let root = initial.first else { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
        guard try first.configuration == root.configuration.formalParameters().entries.map(RecordedTurn.Field.init) else {
            throw CounterexampleReplayError.configurationMismatch(step: 0)
        }
        var matched: Self?
        for candidate in initial {
            guard candidate.hasSameConfiguration(as: root), candidate.copyBounds == root.copyBounds else {
                throw CounterexampleReplayError.configurationMismatch(step: 0)
            }
            guard try candidate._recordedTurn(nil, from: nil, to: candidate.snapshot) == first else { continue }
            if let matched, matched.snapshot != candidate.snapshot { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
            matched = candidate
        }
        guard let start = matched else { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
        return start
    }

    private func replayAction(_ expected: RecordedTurn, at index: Int, cycleStart: Int?) throws -> Action? {
        guard let call = expected.call else {
            guard let cycleStart, index > cycleStart else { throw CounterexampleReplayError.malformedTrace(step: index) }
            return nil
        }
        let matches = try Set(actionCandidates().filter { try formalCall(for: $0) == call })
        guard let selected = matches.first else { throw CounterexampleReplayError.disabledAction(step: index) }
        guard matches.count == 1 else { throw CounterexampleReplayError.ambiguousAction(step: index) }
        return selected
    }

    /// Execute the recorded choice once in replay. Compare the actual consumed
    /// outputs of that attempt, including indistinguishable destination states.
    private mutating func replayMove(_ action: Action, matching expected: RecordedTurn, at index: Int) throws -> RecordedTurn {
        // Every physical turn records its script, including deterministic replies.
        // A missing binding must never start enumerating the sender's siblings.
        guard let choice = expected.choice, choice.inside == expected.inside else {
            throw CounterexampleReplayError.turnMismatch(step: index)
        }
        var chosen: (step: MachineStep<Self>, turn: RecordedTurn)?
        do {
            try replayOccurrence(action, choice: choice, recording: true) { step in
                guard let receipt = step.receipt, receipt.choice == choice,
                      let turn = try _recordedTurn(action, from: snapshot,
                                                   to: step.successor.snapshot, receipt: receipt),
                      turn.matchesOccurrence(expected) else { throw CounterexampleReplayError.turnMismatch(step: index) }
                guard chosen == nil else { throw CounterexampleReplayError.ambiguousAction(step: index) }
                chosen = (step, turn)
                return true
            }
        } catch RecordedChoiceError.mismatch {
            throw CounterexampleReplayError.turnMismatch(step: index)
        }
        guard let chosen else { throw CounterexampleReplayError.turnMismatch(step: index) }
        for request in chosen.step.outputs { _ = try Self._liveOutput(request) }
        self = chosen.step.successor
        return chosen.turn
    }

    /// The authenticated start occupies position zero. The suffix contains only the
    /// remaining positions, including any implicit stutter at the end of a lasso.
    package mutating func replay(afterStart suffix: ArraySlice<RecordedTurn>, cycleStart: Int?, property: Property?) throws {
        let last = suffix.count
        if let cycleStart, !(0..<last).contains(cycleStart) {
            throw CounterexampleReplayError.malformedTrace(step: 0)
        }
        let start = self
        // Stops, state invariants and reachability require only the final state.
        // Move predicates and temporal claims also need the intermediate positions.
        let goal = property.map { Self.reachabilityProperties.contains($0) } ?? false
        let retainPath = cycleStart != nil || (!goal && property.map { !Self.invariantProperties.contains($0) } == true)
        var path: [Identity] = retainPath ? [snapshot] : []
        var selected: RecordedTurn?
        func turn(_ index: Int) -> RecordedTurn { suffix[suffix.startIndex + index - 1] }
        try replaySteps(configuration: start, count: last + 1, hasCommand: { $0 > 0 }, action: { source, index in
            try source.replayAction(turn(index), at: index, cycleStart: cycleStart)
        }, applying: { target, input, index in
            selected = try target.replayMove(input, matching: turn(index), at: index)
        }) { current, before, action, index in
            guard index > 0 else { return true }  // replayStart already checked the complete initial turn.
            defer { selected = nil }
            let expected = turn(index)
            let actual: RecordedTurn
            if let selected {
                actual = selected
            } else if let turn = try current._recordedTurn(action, from: before, to: current.snapshot),
                      turn.matchesOccurrence(expected) {
                actual = turn
            } else {
                throw CounterexampleReplayError.turnMismatch(step: index)
            }
            if retainPath { path.append(current.snapshot) }
            return actual.state == expected.state
        }
        if let cycleStart, path[cycleStart] != snapshot {
            throw CounterexampleReplayError.snapshotMismatch(step: last)
        }
        guard let property else {
            guard cycleStart == nil else { throw CounterexampleReplayError.findingMismatch(step: last) }
            // Match Explore's stop probe. Even a silent physical occurrence
            // refutes a stop, before any later binding can fail.
            let found = try visitOccurrences(for: nil) { _ in false }
            guard try _isStopped(hasSuccessor: found) else {
                throw CounterexampleReplayError.findingMismatch(step: last)
            }
            return
        }
        if let formula = try start._temporalBindings(checking: [property])[property] {
            guard !path.isEmpty, try Self.violates(formula, on: path, cycleStart: cycleStart) else {
                throw CounterexampleReplayError.findingMismatch(step: last)
            }
        } else if goal {
            guard cycleStart == nil, try matchedReachabilityProperties(checking: [property]).contains(property)
            else { throw CounterexampleReplayError.findingMismatch(step: last) }
        } else {
            guard cycleStart == nil,
                  try violatedInvariants(checking: [property], atLevel: last + 1).contains(property) else {
                throw CounterexampleReplayError.findingMismatch(step: last)
            }
        }
    }

    /// Check the formula on this path only. Positions distinguish repeated visits to a state.
    /// Require progress along the recorded edges so implicit stuttering cannot replace the loop.
    /// The original check supplies the fairness verdict for the recorded schedule.
    private static func violates(_ formula: TemporalCondition<_TemporalPredicate<SystemSnapshot>>,
                                 on path: [SystemSnapshot], cycleStart: Int?) throws -> Bool {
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
