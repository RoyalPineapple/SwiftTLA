/// The first point where a recorded counterexample cannot be reproduced by public dispatch.
public enum CounterexampleReplayError: Error, Sendable, CustomStringConvertible {
    case malformedTrace(step: Int)
    case configurationMismatch(step: Int)
    case snapshotMismatch(step: Int)
    case disabledAction(step: Int)
    case ambiguousAction(step: Int)
    case sendFailed(step: Int, reason: any Error)
    case branchEvidenceMismatch(step: Int)
    case branchInspectionFailed(step: Int, reason: any Error)

    public var description: String {
        switch self {
        case .malformedTrace(let step): "The counterexample has an invalid action at step \(step)."
        case .configurationMismatch(let step): "The machine configuration differs at step \(step)."
        case .snapshotMismatch(let step): "The complete execution snapshot differs at step \(step)."
        case .disabledAction(let step): "The recorded action is disabled at step \(step)."
        case .ambiguousAction(let step): "The action at step \(step) has several distinct successors. Public send cannot choose the recorded one."
        case .sendFailed(let step, let reason): "Public send failed at step \(step) with \(reason)."
        case .branchEvidenceMismatch(let step): "The generated yields differ from the recorded branch at step \(step)."
        case .branchInspectionFailed(let step, let reason): "Generated branch inspection failed at step \(step) with \(reason)."
        }
    }
}

/// A checked execution of the recorded actions through an application's public dispatch.
public struct CounterexampleReplay<Machine: StateMachine>: Sendable {
    public let machine: Machine
    fileprivate let branchYields: [[NativeBranchYield]]

    /// Ordered generated yields at a one-based action step, including equal destinations that were coalesced.
    /// An empty array indicates the initial step, an unknown step, or a model without authored branch evidence.
    public func yields(at step: Int) -> [NativeBranchYield] {
        branchYields.indices.contains(step) ? branchYields[step] : []
    }
}

extension SafetyCounterexample {
    /// Checks the exact start and compares the complete snapshot and configuration after every send.
    /// The closure must call the actual application operation, such as `{ try $0.send($1) }`.
    /// Generated models with authored branches also check the retained arm and expose all yield occurrences.
    /// A replay establishes the execution path. The original check supplies the property verdict.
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

        var checking: CheckingContext<Machine.CheckingRegisters>?
        if trace.count > 1, !Machine.authoredBranchLocations.isEmpty || !branchIDs.isEmpty {
            do {
                checking = try CheckingContext(registers: start.initialCheckingRegisters())
            } catch {
                throw CounterexampleReplayError.branchInspectionFailed(step: 1, reason: error)
            }
        }
        var current = start
        var branchYields: [[NativeBranchYield]] = [[]]
        for index in trace.indices.dropFirst() {
            try Task.checkCancellation()
            let step = trace[index]
            guard let action = step.action else { throw CounterexampleReplayError.malformedTrace(step: index) }
            let previous = current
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

            var yields: [NativeBranchYield] = []
            if var context = checking {
                let successors: [Machine]
                do {
                    try context.advanceLevel()
                    context.startRecordingBranchYields()
                    successors = try previous.successors(for: action, checking: &context)
                } catch {
                    throw CounterexampleReplayError.branchInspectionFailed(step: index, reason: error)
                }
                yields = context.finishRecordingBranchYields()
                let retained = yields.filter(\.retained)
                guard successors.count == 1, successors.first?.snapshot == step.state, retained.count == 1 else {
                    throw CounterexampleReplayError.branchEvidenceMismatch(step: index)
                }
                if let arm = branchIDs[index], retained[0].arm != arm {
                    throw CounterexampleReplayError.branchEvidenceMismatch(step: index)
                }
                checking = context
            }
            branchYields.append(yields)
        }
        return CounterexampleReplay(machine: current, branchYields: branchYields)
    }
}
