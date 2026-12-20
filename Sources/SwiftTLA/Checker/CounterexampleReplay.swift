/// The first point where a recorded counterexample cannot be reproduced.
public enum CounterexampleReplayError: Error, Sendable, CustomStringConvertible {
    case malformedTrace(step: Int)
    case configurationMismatch(step: Int)
    case snapshotMismatch(step: Int)
    case disabledAction(step: Int)
    case ambiguousAction(step: Int)
    case sendFailed(step: Int, reason: any Error)
    case branchEvidenceMismatch(step: Int)

    public var description: String {
        switch self {
        case .malformedTrace(let step): "The counterexample has an invalid action at step \(step)."
        case .configurationMismatch(let step): "The machine configuration differs at step \(step)."
        case .snapshotMismatch(let step): "The complete execution snapshot differs at step \(step)."
        case .disabledAction(let step): "The recorded action is disabled at step \(step)."
        case .ambiguousAction(let step): "The action at step \(step) has several distinct successors. Public send cannot choose the recorded one."
        case .sendFailed(let step, let reason): "Dispatch failed at step \(step) with \(reason)."
        case .branchEvidenceMismatch(let step): "The checking run's recorded yields disagree with its recorded arm at step \(step)."
        }
    }
}

/// A generated machine that exposes action dispatch: `step(_:)` takes one action as one step and nothing more, as a
/// trace records it. An application's `send(_:)` takes the inside steps after its input too (`LiveMachine`).
public protocol PublicDispatchMachine: GeneratedModelMachine {
    mutating func step(_ action: Action) throws
}

/// The endpoint after checking the snapshots and configuration of a recorded counterexample.
public struct CounterexampleReplay<Machine: StateMachine>: Sendable {
    public enum Dispatch: Equatable, Sendable {
        /// For each recorded action, replay called the machine's public `send` requirement.
        case publicSend
        /// The supplied callback determined how each recorded action was handled.
        case callerSupplied
    }

    /// Endpoint evidence issued after replay through public send matched every complete snapshot and configuration.
    public struct PublicSendEvidence: Sendable {
        public let machine: Machine
        public let stepCount: Int

        fileprivate init(machine: Machine, stepCount: Int) {
            self.machine = machine
            self.stepCount = stepCount
        }
    }

    public let machine: Machine
    public let dispatch: Dispatch
    fileprivate let stepCount: Int
    fileprivate let branchEvidence: [Int: ObservedBranchEvidence]

    /// Available for an invocation that used the machine's public send requirement throughout the replay.
    public var publicSendEvidence: PublicSendEvidence? {
        guard dispatch == .publicSend else { return nil }
        return .init(machine: machine, stepCount: stepCount)
    }

    /// Ordered yields recorded for this transition by the original check, including coalesced occurrences where available.
    /// Public dispatch does not report branch yields. An empty array means no evidence was retained for this step.
    public func yields(at step: Int) -> [NativeBranchYield] {
        branchEvidence[step]?.yields ?? []
    }

    /// Whether the original check recorded all yield occurrences for this transition.
    /// Partial evidence can occur when checking stopped early or a coalesced yield could not be tied to a destination.
    public func hasCompleteYieldEvidence(at step: Int) -> Bool {
        branchEvidence[step]?.isPartial == false
    }
}

extension SafetyCounterexample {
    /// Applies a caller-supplied callback and compares the complete snapshots and configuration.
    /// A matching result establishes what the callback reproduced. The original check supplies the property verdict
    /// and authored branch evidence, including evidence from checking-only registers.
    public func replay(from start: Machine, sending send: (inout Machine, Machine.Action) throws -> Void) throws -> CounterexampleReplay<Machine> {
        try replay(from: start, dispatch: .callerSupplied, applying: send)
    }

    private func replay(
        from start: Machine,
        dispatch: CounterexampleReplay<Machine>.Dispatch,
        applying apply: (inout Machine, Machine.Action) throws -> Void
    ) throws -> CounterexampleReplay<Machine> {
        var control = try ReplayControl.Machine.makeMachine(configuration: .init(traceCount: trace.count))
        var current = start
        var dispatchFailure: (any Error)?
        while control.state.phase != .done {
            let state = control.state
            let index = state.step
            switch state.phase {
            case .shape:
                if index > 0 { try Task.checkCancellation() }
                let hasAction = trace.indices.contains(index) && trace[index].action != nil
                try control.step(.answerShape(hasAction: hasAction))
            case .branch:
                let arm = branchIDs[index]
                let evidence = branchEvidence[index]
                let matchesArm = if let arm, let evidence {
                    evidence.yields.contains(where: { $0.retained && $0.arm == arm })
                } else { false }
                try control.step(.answerBranch(hasEvidence: arm != nil && evidence != nil, matchesArm: matchesArm))
            case .dispatch:
                guard let action = trace[index].action else { throw CounterexampleReplayError.malformedTrace(step: index) }
                do {
                    try applyReplayAction(action, to: &current, step: index, applying: apply)
                } catch {
                    dispatchFailure = error
                }
                try control.step(.answerDispatch(succeeded: dispatchFailure == nil))
            case .configuration:
                try control.step(.answerConfiguration(matches: current.hasSameConfiguration(as: configurationSource)))
            case .snapshot:
                try control.step(.answerSnapshot(matches: current.snapshot == trace[index].state))
            case .done:
                break
            }
        }
        let result = control.state
        switch result.verdict {
        case .malformed: throw CounterexampleReplayError.malformedTrace(step: result.step)
        case .branchMismatch: throw CounterexampleReplayError.branchEvidenceMismatch(step: result.step)
        case .dispatchFailure:
            guard let dispatchFailure else { throw ExplorationError.configurationMismatch }
            throw dispatchFailure
        case .configurationMismatch: throw CounterexampleReplayError.configurationMismatch(step: result.step)
        case .snapshotMismatch: throw CounterexampleReplayError.snapshotMismatch(step: result.step)
        case .pending: throw ExplorationError.configurationMismatch
        case .succeeded: break
        }
        return CounterexampleReplay(machine: current, dispatch: dispatch, stepCount: result.dispatched, branchEvidence: branchEvidence)
    }
}

func applyReplayAction<Machine: StateMachine>(
    _ action: Machine.Action, to machine: inout Machine, step: Int,
    applying apply: (inout Machine, Machine.Action) throws -> Void
) throws {
    do {
        try apply(&machine, action)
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

extension SafetyCounterexample where Machine: PublicDispatchMachine {
    /// Sends each recorded action through the machine's public `send`.
    /// The start and every arrival must match the recorded complete snapshot and configuration.
    /// The original check supplies the property verdict and any authored branch evidence.
    /// Calls public send and compares the complete snapshot at every recorded step.
    /// A refused or ambiguous action stops replay at that step.
    public func replay(from start: Machine) throws -> CounterexampleReplay<Machine> {
        try replay(from: start, dispatch: .publicSend) { try $0.step($1) }
    }
}
