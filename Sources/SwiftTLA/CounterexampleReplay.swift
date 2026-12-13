/// The first point where a recorded counterexample cannot be reproduced by public dispatch.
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
        case .sendFailed(let step, let reason): "Public send failed at step \(step) with \(reason)."
        case .branchEvidenceMismatch(let step): "The checking run's recorded yields disagree with its recorded arm at step \(step)."
        }
    }
}

/// A checked execution of the recorded actions through an application's public dispatch.
public struct CounterexampleReplay<Machine: StateMachine>: Sendable {
    public let machine: Machine
    fileprivate let branchEvidence: [Int: ObservedBranchEvidence]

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
    /// Checks the exact start and compares the complete snapshot and configuration after every send.
    /// The closure must call the actual application operation, such as `{ try $0.send($1) }`.
    /// The replay establishes which actions and snapshots public execution can reproduce. The original check
    /// supplies the property verdict and any authored branch evidence, including evidence from checking-only registers.
    public func replay(from start: Machine, sending send: (inout Machine, Machine.Action) throws -> Void) throws -> CounterexampleReplay<Machine> {
        guard let initial = trace.first, initial.action == nil else {
            throw CounterexampleReplayError.malformedTrace(step: 0)
        }
        guard start.hasSameConfiguration(as: configurationSource) else {
            throw CounterexampleReplayError.configurationMismatch(step: 0)
        }
        guard start.snapshot == initial.state else {
            throw CounterexampleReplayError.snapshotMismatch(step: 0)
        }

        var current = start
        for index in trace.indices.dropFirst() {
            try Task.checkCancellation()
            let step = trace[index]
            guard let action = step.action else { throw CounterexampleReplayError.malformedTrace(step: index) }
            if let arm = branchIDs[index], let evidence = branchEvidence[index],
               !evidence.yields.contains(where: { $0.retained && $0.arm == arm }) {
                throw CounterexampleReplayError.branchEvidenceMismatch(step: index)
            }
            do {
                try send(&current, action)
            } catch GeneratedMachineError.noMatchingSuccessor {
                throw CounterexampleReplayError.disabledAction(step: index)
            } catch GeneratedMachineError.ambiguousAction {
                throw CounterexampleReplayError.ambiguousAction(step: index)
            } catch let cancellation as CancellationError {
                throw cancellation
            } catch {
                throw CounterexampleReplayError.sendFailed(step: index, reason: error)
            }
            guard current.hasSameConfiguration(as: configurationSource) else {
                throw CounterexampleReplayError.configurationMismatch(step: index)
            }
            guard current.snapshot == step.state else {
                throw CounterexampleReplayError.snapshotMismatch(step: index)
            }
        }
        return CounterexampleReplay(machine: current, branchEvidence: branchEvidence)
    }
}
