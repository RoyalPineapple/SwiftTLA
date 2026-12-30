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
        try ChoicePicker.$current.withValue(nil) {
            if recording { try TurnReceipt.recording(execute) } else { try execute() }
        }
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
