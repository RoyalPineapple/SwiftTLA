import SwiftTLA
import SwiftTLAMacros

/// Controls the reproduction of a recorded counterexample through a machine's action dispatch.
///
/// ## Why this matters
///
/// A check report can contain a sequence of snapshots and the actions between them. The developer can ask the runtime to replay that sequence.
/// A replay has to reproduce the complete snapshots and the original configuration at every step. A public send can fail or choose a result different from the one recorded during a check.
/// The first mismatch must stop replay before any later action runs.
///
/// ## Configuration and observations
///
/// `CounterexampleReplay.swift` holds the recorded snapshots, actions, branch evidence, and the callback that performs each dispatch.
/// The model configuration supplies `traceCount`, the number of trace entries. `step` is the current zero-based entry.
/// Entry zero must contain an initial snapshot and no action. Every later entry must contain the action that leads to the recorded snapshot.
///
/// `matched` counts accepted complete snapshots. `dispatched` counts successful dispatches.
/// `shapesAccepted`, `branchesAccepted` and `configurationsAccepted` count the intermediate approvals.
/// The observation flags retain the most recent shape, branch, dispatch, configuration and snapshot answers independently of the verdict.
///
/// ## Replay sequence
///
/// 1. `answerShape` checks that the current trace entry exists and has the proper action shape.
/// 2. For a later entry, `answerBranch` checks the recorded branch evidence when that evidence exists. If it contradicts the recorded arm, replay stops before dispatch.
/// 3. `.dispatch` requests the actual callback. `answerDispatch` reports whether it succeeded. The driver preserves the original mapped error if dispatch fails.
/// 4. `answerConfiguration` checks that the current machine still has the recorded configuration.
/// 5. `answerSnapshot` checks the complete current snapshot against the trace entry.
/// 6. A match advances to the next trace entry. The final match gives `.succeeded`.
///
/// At entry zero, the model requests the configuration and snapshot checks directly after the shape check. It requires no dispatch for the initial snapshot.
/// Any failure sets `.done` immediately. The `verdict` identifies the kind of failure and `step` identifies the first offending entry.
///
/// ## What the model checks
///
/// Every stage must account for the approved prefix before it. The claims require shape and branch approval before a successful dispatch, then configuration approval before snapshot approval.
/// Failure reasons must agree with the recorded observations. A successful replay must match every trace entry and complete exactly one dispatch per later entry.
/// `terminates` requires every finite replay with supplied answers to end under `@Fair`.
/// The generated model decides which checks and dispatches to request. The runtime compares the actual typed values and executes the callback, then converts the verdict into result evidence or an error.
@Fair
@TLAModel
package struct ReplayControl {
    package enum Phase: String, CaseIterable, Sendable {
        case shape, branch, dispatch, configuration, snapshot, done
    }

    package enum Verdict: String, CaseIterable, Sendable {
        case pending, succeeded, malformed, branchMismatch, dispatchFailure, configurationMismatch, snapshotMismatch
    }

    package let traceCount: Int
    private(set) package var phase: Phase = .shape
    private(set) package var verdict: Verdict = .pending
    private(set) package var step: Int = 0
    private(set) package var dispatched: Int = 0
    private(set) package var matched: Int = 0
    /// Independently counted approvals of intermediate checks and the evidence most recently supplied at each stage.
    private(set) package var shapesAccepted: Int = 0
    private(set) package var branchesAccepted: Int = 0
    private(set) package var configurationsAccepted: Int = 0
    private(set) package var observedAction: Bool = false
    private(set) package var observedBranchEvidence: Bool = false
    private(set) package var observedBranchMatch: Bool = false
    private(set) package var observedDispatch: Bool = false
    private(set) package var observedConfiguration: Bool = false
    private(set) package var observedSnapshot: Bool = false

    @Assumption var validTraceCount: Bool { traceCount >= 0 }

    @Action mutating func answerShape(hasAction: Bool) throws {
        try #when(phase == .shape)
        observedAction = hasAction
        if step >= traceCount || ((step == 0) == hasAction) {
            verdict = .malformed
            phase = .done
        } else {
            shapesAccepted += 1
            phase = step == 0 ? .configuration : .branch
        }
    }

    @Action mutating func answerBranch(hasEvidence: Bool, matchesArm: Bool) throws {
        try #when(phase == .branch)
        observedBranchEvidence = hasEvidence
        observedBranchMatch = matchesArm
        if hasEvidence && !matchesArm {
            verdict = .branchMismatch
            phase = .done
        } else {
            branchesAccepted += 1
            phase = .dispatch
        }
    }

    @Action mutating func answerDispatch(succeeded: Bool) throws {
        try #when(phase == .dispatch)
        observedDispatch = succeeded
        if succeeded {
            dispatched += 1
            phase = .configuration
        } else {
            verdict = .dispatchFailure
            phase = .done
        }
    }

    @Action mutating func answerConfiguration(matches: Bool) throws {
        try #when(phase == .configuration)
        observedConfiguration = matches
        if matches {
            configurationsAccepted += 1
            phase = .snapshot
        } else {
            verdict = .configurationMismatch
            phase = .done
        }
    }

    @Action mutating func answerSnapshot(matches: Bool) throws {
        try #when(phase == .snapshot)
        observedSnapshot = matches
        if matches {
            matched += 1
            if matched == traceCount {
                verdict = .succeeded
                phase = .done
            } else {
                step += 1
                phase = .shape
            }
        } else {
            verdict = .snapshotMismatch
            phase = .done
        }
    }

    @Invariant var cursorCountsMatchedPrefix: Bool {
        step >= 0 && step <= traceCount && matched >= 0 && matched <= traceCount
            && (verdict == .succeeded ? matched == step + 1 : matched == step)
    }

    @Invariant var dispatchFollowsPrecedingMatches: Bool {
        dispatched >= 0 && dispatched <= step && (step == 0 || dispatched >= step - 1)
            && (phase != .dispatch || dispatched == step - 1)
    }

    @Invariant var arrivalChecksFollowDispatch: Bool {
        (phase != .configuration && phase != .snapshot) || dispatched == step
    }

    @Invariant var acceptedChecksFollowTraceOrder: Bool {
        let shapeAccepted = phase != .shape && verdict != .malformed
        let branchAccepted = step > 0 && (phase == .dispatch || phase == .configuration || phase == .snapshot
            || (phase == .done && verdict != .malformed && verdict != .branchMismatch))
        let dispatchAccepted = step > 0 && (phase == .configuration || phase == .snapshot
            || verdict == .configurationMismatch || verdict == .snapshotMismatch || verdict == .succeeded)
        let configurationAccepted = phase == .snapshot || verdict == .snapshotMismatch || verdict == .succeeded
        let priorBranches = step > 0 ? step - 1 : 0
        return shapesAccepted == step + (shapeAccepted ? 1 : 0)
            && branchesAccepted == priorBranches + (branchAccepted ? 1 : 0)
            && dispatched == priorBranches + (dispatchAccepted ? 1 : 0)
            && configurationsAccepted == step + (configurationAccepted ? 1 : 0)
    }

    @Invariant var failureReasonsMatchObservations: Bool {
        (verdict != .malformed || step >= traceCount || ((step == 0) == observedAction))
            && (verdict != .branchMismatch || (observedBranchEvidence && !observedBranchMatch))
            && (verdict != .dispatchFailure || !observedDispatch)
            && (verdict != .configurationMismatch || !observedConfiguration)
            && (verdict != .snapshotMismatch || !observedSnapshot)
    }

    @Invariant var approvalsRequireMatchingObservations: Bool {
        let hasShape = phase != .shape && verdict != .malformed
        let hasBranch = step > 0 && branchesAccepted == step
        let hasDispatch = step > 0 && dispatched == step
        let hasConfig = configurationsAccepted > step
        return (!hasShape || (step < traceCount && observedAction == (step != 0)))
            && (!hasBranch || !observedBranchEvidence || observedBranchMatch)
            && (!hasDispatch || observedDispatch) && (!hasConfig || observedConfiguration)
            && (verdict != .succeeded || observedSnapshot)
    }

    @Invariant var successMatchesWholeTrace: Bool {
        verdict != .succeeded || (traceCount > 0 && matched == traceCount && dispatched == traceCount - 1)
    }

    @Invariant var branchFailurePrecedesDispatch: Bool {
        (verdict != .branchMismatch && verdict != .dispatchFailure) || (step > 0 && dispatched == step - 1)
    }

    @Invariant var doneHasVerdict: Bool { (phase == .done) == (verdict != .pending) }

    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
