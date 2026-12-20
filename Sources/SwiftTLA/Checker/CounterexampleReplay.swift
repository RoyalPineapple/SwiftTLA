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

/// A generated machine that exposes action dispatch: `step(_:)` takes one action as one step and nothing more, as a
/// trace records it. An application's `send(_:)` takes the inside steps after its input too (`LiveMachine`).
public protocol PublicDispatchMachine: GeneratedModelMachine {
    mutating func step(_ action: Action) throws
}

/// The endpoint after checking the snapshots and configuration of a recorded counterexample.
public struct CounterexampleReplay<Machine: StateMachine>: Sendable {
    public enum Dispatch: Equatable, Sendable {
        /// Replay called the machine's public `step` once per action.
        case publicSend
        /// The supplied callback determined how each recorded action was handled.
        case callerSupplied
    }

    /// Endpoint evidence issued after replay through public step matched every complete snapshot and configuration.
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

    /// Available for an invocation that used the machine's public step requirement throughout the replay.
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
        guard let initial = trace.first, initial.action == nil else {
            throw CounterexampleReplayError.malformedTrace(step: 0)
        }
        var current = start
        try current.replaySteps(from: initial.state, configuration: configurationSource, count: trace.count - 1,
                                action: { index in
            guard let action = trace[index].action else { throw CounterexampleReplayError.malformedTrace(step: index) }
            if let arm = branchIDs[index], let evidence = branchEvidence[index],
               !evidence.yields.contains(where: { $0.retained && $0.arm == arm }) {
                throw CounterexampleReplayError.branchEvidenceMismatch(step: index)
            }
            return action
        }, arrival: { trace[$0].state }, applying: apply)
        return CounterexampleReplay(machine: current, dispatch: dispatch, stepCount: trace.count - 1, branchEvidence: branchEvidence)
    }
}

extension StateMachine {
    /// Step zero checks the start. Only a temporal witness can supply a stutter.
    mutating func replaySteps(from initial: Snapshot, configuration: Self, count: Int,
                              action: (Int) throws -> Action?, arrival: (Int) -> Snapshot,
                              applying apply: (inout Self, Action) throws -> Void) throws {
        try replaySteps(count: count, action: { _, index in try action(index) },
                        applying: { current, action, _ in try apply(&current, action) }) { machine, _, _, index in
            guard machine.hasSameConfiguration(as: configuration) else {
                throw CounterexampleReplayError.configurationMismatch(step: index)
            }
            guard machine.snapshot == (index == 0 ? initial : arrival(index)) else {
                throw CounterexampleReplayError.snapshotMismatch(step: index)
            }
        }
    }

    mutating func replaySteps(count: Int, action: (Self, Int) throws -> Action?,
                              applying apply: (inout Self, Action, Int) throws -> Void,
                              check: (Self, Snapshot?, Action?, Int) throws -> Void) throws {
        try check(self, nil, nil, 0)
        for offset in 0..<count {
            try Task.checkCancellation()
            let index = offset + 1
            let before = snapshot
            let next = try action(self, index)
            if let next { try applyReplayAction(next, to: &self, step: index, applying: apply) }
            try check(self, before, next, index)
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

extension SafetyCounterexample where Machine: PublicDispatchMachine {
    /// Takes each recorded action through the machine's public `step`.
    /// The start and every arrival must match the recorded complete snapshot and configuration.
    /// The original check supplies the property verdict and any authored branch evidence.
    /// A refused or ambiguous action stops replay at that step.
    public func replay(from start: Machine) throws -> CounterexampleReplay<Machine> {
        try replay(from: start, dispatch: .publicSend) { try $0.step($1) }
    }
}
