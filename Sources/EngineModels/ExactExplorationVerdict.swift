import SwiftTLA
import SwiftTLAMacros

/// Decides which missing evidence prevents a report from establishing exact exploration of its selected claims.
///
/// ## Why this matters
///
/// A search can finish with every retained state checked and still lack evidence about some possible behaviors.
/// For example, a VIEW can combine snapshots with different unprojected values. Exhaustion of the VIEW representatives does not establish exact exploration of all snapshots.
/// A fingerprint comparison also permits different complete snapshots to share an identity. Exact exploration therefore requires stronger coverage.
///
/// ## Observations
///
/// `CheckReport.swift` collects the observed scope and property results from the checker. The model accepts these observations as Boolean configuration values.
/// The full graph and its property payloads remain in the report. The generated helpers decide which limitations apply to that evidence.
///
/// The `Limit` enum includes every reason that the report can give.
///
/// - `.projected` describes a VIEW. `.fingerprints` describes fingerprint comparison.
/// - `.starts` applies unless the search enumerates all initial states, uses the configured candidates, and establishes the expected start set.
/// - `.stopped` means the search did not exhaust its scope. `.excluded` means that constraints or other rules excluded candidates.
/// - `.traversalDependent` means that checking context affects the behavior. `.unavailable` means that the traversal evidence does not establish the reported result.
/// - `.propertiesNotSelected` and `.propertiesUndetermined` describe missing or inconclusive property observations.
/// - `.deadlockNotSelected` and `.deadlockUndetermined` describe missing or inconclusive deadlock evidence when the caller requires it.
///
/// `scopeLimitApplies` handles search coverage. `claimLimitApplies` handles the available claim and deadlock evidence.
/// The report calls both helpers for each reason in order, and retains every applicable reason with its typed details.
/// Several reasons can apply to one report. A search can both use a VIEW and stop at a state limit, for example.
///
/// ## What the model checks
///
/// `assess` selects a reason and sets `applies`. The model checker tries every `Limit` value for the supplied configuration.
/// `limitsDescribeEvidence` specifies the exact condition for each reason independently of the two helper calls.
/// `terminates` requires the assessment to complete. These checks cover how the report interprets supplied evidence. The graph search supplies the evidence itself.
@Fair
@TLAModel
package struct ExactExplorationVerdict {
    package enum Limit: String, CaseIterable, Sendable {
        case projected, fingerprints, starts, stopped, excluded, traversalDependent, unavailable
        case propertiesNotSelected, propertiesUndetermined, deadlockNotSelected, deadlockUndetermined
    }

    package let projected: Bool
    package let fingerprints: Bool
    package let exhaustiveStarts: Bool
    package let configuredStarts: Bool
    package let startsMatch: Bool
    package let exhausted: Bool
    package let excluded: Bool
    package let traversalDependent: Bool
    package let traversalAvailable: Bool
    package let missingProperties: Bool
    package let unknownProperties: Bool
    package let needsDeadlock: Bool
    package let deadlockSelected: Bool
    package let deadlockDefinite: Bool

    private(set) var limit: Limit = .projected
    private(set) package var applies: Bool = false
    private(set) package var finished: Bool = false

    package static func scopeLimitApplies(_ limit: Limit, projected: Bool, fingerprints: Bool, exhaustiveStarts: Bool,
                                          configuredStarts: Bool, startsMatch: Bool, exhausted: Bool, excluded: Bool) -> Bool {
        (limit == .projected && projected) || (limit == .fingerprints && fingerprints)
            || (limit == .starts && (!exhaustiveStarts || !configuredStarts || !startsMatch))
            || (limit == .stopped && !exhausted) || (limit == .excluded && excluded)
    }

    package static func claimLimitApplies(_ limit: Limit, traversalDependent: Bool, traversalAvailable: Bool,
                                          missingProperties: Bool, unknownProperties: Bool, needsDeadlock: Bool,
                                          deadlockSelected: Bool, deadlockDefinite: Bool) -> Bool {
        (limit == .traversalDependent && traversalDependent) || (limit == .unavailable && !traversalAvailable)
            || (limit == .propertiesNotSelected && missingProperties) || (limit == .propertiesUndetermined && unknownProperties)
            || (limit == .deadlockNotSelected && needsDeadlock && !deadlockSelected)
            || (limit == .deadlockUndetermined && needsDeadlock && deadlockSelected && !deadlockDefinite)
    }

    @Action mutating func assess(reason: Limit) throws {
        try #when(!finished)
        limit = reason
        applies = Self.scopeLimitApplies(reason, projected: projected, fingerprints: fingerprints, exhaustiveStarts: exhaustiveStarts,
            configuredStarts: configuredStarts, startsMatch: startsMatch, exhausted: exhausted, excluded: excluded)
            || Self.claimLimitApplies(reason, traversalDependent: traversalDependent, traversalAvailable: traversalAvailable,
                missingProperties: missingProperties, unknownProperties: unknownProperties, needsDeadlock: needsDeadlock,
                deadlockSelected: deadlockSelected, deadlockDefinite: deadlockDefinite)
        finished = true
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(finished) }

    @Invariant var limitsDescribeEvidence: Bool {
        !finished || ((limit == .projected ? applies == projected : true)
            && (limit == .fingerprints ? applies == fingerprints : true)
            && (limit == .starts ? applies == (!exhaustiveStarts || !configuredStarts || !startsMatch) : true)
            && (limit == .stopped ? applies == !exhausted : true) && (limit == .excluded ? applies == excluded : true)
            && (limit == .traversalDependent ? applies == traversalDependent : true)
            && (limit == .unavailable ? applies == !traversalAvailable : true)
            && (limit == .propertiesNotSelected ? applies == missingProperties : true)
            && (limit == .propertiesUndetermined ? applies == unknownProperties : true)
            && (limit == .deadlockNotSelected ? applies == (needsDeadlock && !deadlockSelected) : true)
            && (limit == .deadlockUndetermined ? applies == (needsDeadlock && deadlockSelected && !deadlockDefinite) : true))
    }
    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
