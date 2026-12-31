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
        }
    }
}

/// Strict dispatch of a recorded action, including process turns.
public protocol PublicDispatchMachine: GeneratedModelMachine {
    /// One step as a check takes it: several outcomes throw `GeneratedMachineError.ambiguousAction`.
    mutating func _step(_ action: Action) throws
}

extension StateMachine {
    /// The start has already been authenticated. Replay owns the cursor. A
    /// failed operation or comparison leaves only the confirmed prefix visible.
    package mutating func replayRecords(
        count: Int,
        operation: (Self, Int) throws -> (Action, RecordedChoice),
        validate: (Self, MachineStep<Self>, Int) throws -> Void
    ) throws {
        var replay = Replay()
        replay.recorded(occurrences: count)
        while true {
            guard replay._swiftTLAOutputs._said.count == 1, let request = replay._swiftTLAOutputs._said.first else {
                throw CounterexampleReplayError.malformedTrace(step: replay.step)
            }
            replay._swiftTLAOutputs._said.removeAll(keepingCapacity: true)
            switch request {
            case .confirmed: return
            case .diverged(let index): throw CounterexampleReplayError.malformedTrace(step: index)
            case .confirm(let index):
                do {
                    try Task.checkCancellation()
                    let (action, choice) = try operation(self, index)
                    guard let arrival = try selectedOccurrence(action, choice: choice, ordinal: 1) else {
                        throw CounterexampleReplayError.disabledAction(step: index)
                    }
                    guard arrival.successor.hasSameConfiguration(as: self) else {
                        throw CounterexampleReplayError.configurationMismatch(step: index)
                    }
                    try validate(self, arrival, index)
                    self = arrival.successor
                } catch {
                    try replay.stepped(taken: false)
                    switch error {
                    case is CancellationError, is CounterexampleReplayError: throw error
                    case RecordedChoiceError.mismatch: throw CounterexampleReplayError.turnMismatch(step: index)
                    case GeneratedMachineError.noMatchingSuccessor: throw CounterexampleReplayError.disabledAction(step: index)
                    case GeneratedMachineError.ambiguousAction: throw CounterexampleReplayError.ambiguousAction(step: index)
                    default: throw CounterexampleReplayError.sendFailed(step: index, reason: error)
                    }
                }
                try replay.stepped(taken: true)
            }
        }
    }

    /// A script selects one exact attempt. Unscripted graph moves are addressed
    /// by successful occurrence number within this action.
    fileprivate func selectedOccurrence(_ action: Action, choice: RecordedChoice?, ordinal: Int) throws -> MachineStep<Self>? {
        var remaining = choice == nil ? ordinal : 1
        var selected: MachineStep<Self>?
        try replayOccurrence(action, choice: choice) { step in
            remaining -= 1
            if remaining > 0 { return true }
            guard selected == nil else { throw RecordedChoiceError.mismatch }
            selected = step
            return false
        }
        return selected
    }
    /// Replay asks the checking producer for a physical occurrence, including
    /// silent turns. It must not consume application replies or random draws.
    package func replayOccurrence(_ action: Action, choice: RecordedChoice?,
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
        guard let choice else { return try visit(nil) }
        try withRecordedChoice(choice) { try visit($0) }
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
        guard let step = try source.selectedOccurrence(action, choice: choice?.script, ordinal: ordinal),
              receipt == nil || step.recordedReceipt() == receipt,
              step.successor.hasSameConfiguration(as: source), step.successor.snapshot == target else { return false }
        current = step.successor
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

extension SystemSnapshot {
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
            guard try candidate._recordedTurn(nil, from: nil, to: candidate) == first else { continue }
            if let matched, matched != candidate { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
            matched = candidate
        }
        guard let start = matched else { throw CounterexampleReplayError.snapshotMismatch(step: 0) }
        return start
    }

    /// Reduction proves finite findings only. Reproduce the recorded operations
    /// before asking whether the concrete endpoint establishes the finding.
    package mutating func replay(afterStart suffix: ArraySlice<RecordedTurn>) throws {
        func turn(_ index: Int) -> RecordedTurn { suffix[suffix.startIndex + index - 1] }
        try replayRecords(count: suffix.count, operation: { source, index in
            let expected = turn(index)
            guard let call = expected.call else { throw CounterexampleReplayError.malformedTrace(step: index) }
            guard let choice = expected.choice, choice.inside == expected.inside else {
                throw CounterexampleReplayError.turnMismatch(step: index)
            }
            let matches = try Set(source.actionCandidates().filter { try source.formalCall(for: $0) == call })
            guard let action = matches.first else { throw CounterexampleReplayError.disabledAction(step: index) }
            guard matches.count == 1 else { throw CounterexampleReplayError.ambiguousAction(step: index) }
            return (action, choice)
        }, validate: { source, arrival, index in
            let expected = turn(index)
            guard let receipt = arrival.receipt, receipt.choice == expected.choice,
                  let actual = try source._recordedTurn(arrival.action, from: source, to: arrival.successor, receipt: receipt),
                  actual.matchesOccurrence(expected) else { throw CounterexampleReplayError.turnMismatch(step: index) }
            guard actual.state == expected.state else { throw CounterexampleReplayError.snapshotMismatch(step: index) }
            for output in arrival.outputs { _ = try Self._liveOutput(output) }
        })
    }

    package func validateFinding(_ property: Property?, after steps: Int) throws {
        let recurs: Bool
        if let property {
            if Self.reachabilityProperties.contains(property) {
                recurs = try matchedReachabilityProperties(checking: [property]).contains(property)
            } else {
                recurs = try Self.invariantProperties.contains(property)
                    && violatedInvariants(checking: [property], atLevel: steps + 1).contains(property)
            }
        } else {
            let found = try visitOccurrences(for: nil) { _ in false }
            recurs = try _isStopped(hasSuccessor: found)
        }
        guard recurs else { throw CounterexampleReplayError.findingMismatch(step: steps) }
    }
}
