import SwiftTLA
import SwiftTLAMacros

/// Turns observations from the checker into claim results, a requirements summary and a report outcome.
///
/// ## Why this matters
///
/// A complete search can establish that every checked state satisfies an invariant. A partial search can expose a violation without establishing that all states satisfy it.
/// The user can also ask to reach a goal state. A goal with a known witness is reached, even if the search omits other states.
///
/// A reachability goal and an invariant assign different meanings to a positive observation.
/// For a goal, a positive observation is `.reached`. For an invariant, it is `.held`.
/// An unknown result stays `.undetermined`. The model must preserve this distinction as it builds the report.
///
/// ## Observations and decisions
///
/// The runtime supplies the observed claims, any explicit user expectations, the deadlock result and the state-limit result.
/// `Observation` describes whether evidence says satisfied, violated or undetermined. `Claim` describes that evidence in terms of its goal or property.
/// `Deadlock` includes `.notSelected` for checks where the caller did not select a deadlock claim.
/// `expectedObservation` supplies the default satisfied expectation for an ordinary property. A goal needs an explicit expectation to count as a requirement.
///
/// For safety, a concrete violation is decisive. If fingerprints omit complete snapshots, an absence of violations is insufficient evidence for satisfaction.
/// For reachability, a goal witness is decisive. A missing result or an omission of relevant snapshots can leave the result undetermined.
///
/// `record` considers observations in order. The requirements summary remains failed after a mismatch. A missing observation makes an otherwise unfailed requirement summary undetermined.
/// A summary with no requirements stays `.noRequirements`. Matching requirements set `.metWithinScope`.
///
/// `finish` selects the outcome of an individual check from the supplied list of claims in name order.
/// `firstRank` searches for the earliest matching claim. It returns a zero-based index, or `-1` when no claim matches.
/// The priority is the first violated claim, then a deadlock, then a state limit, then the first undetermined claim.
/// An undetermined selected deadlock claim follows those outcomes. Otherwise the outcome is `.held`.
///
/// ## What the model checks
///
/// The invariants check that the requirement counts and summary agree, and that omission of snapshots cannot establish unsupported positive results.
/// They also check the distinction between ordinary claims and goals and the report priority in name order.
/// `maximumRequirements` bounds the observations in a model check. `terminates` requires the report to finish after the observations arrive.
/// `CheckReport.swift` calls the same generated decision helpers. `ModelCheckChild.swift` uses the priority and rank helpers to select the report and its trace.
@Fair
@TLAModel
package struct CheckVerdict {
    package enum Observation: String, CaseIterable, Sendable {
        case satisfied, violated, undetermined
    }
    package enum Summary: String, CaseIterable, Sendable {
        case noRequirements, metWithinScope, failed, undetermined
    }
    package enum Claim: String, CaseIterable, Sendable {
        case held, violated, reached, notReached, undetermined
    }
    package enum Deadlock: String, CaseIterable, Sendable {
        case notSelected, absent, present, undetermined
    }
    package enum Report: String, CaseIterable, Sendable {
        case pending, held, violated, deadlock, stateLimit, undeterminedClaim, undeterminedDeadlock
    }

    package let maximumRequirements: Int
    package let claims: [Claim]
    package let deadlock: Deadlock
    package let stateLimit: Bool
    private(set) package var recorded: Int = 0
    private(set) package var selectedRequirements: Int = 0
    private(set) var lastObservation: Observation = .undetermined
    private(set) var lastExplicit: Observation = .undetermined
    private(set) var lastWasGoal: Bool = false
    private(set) package var lastExpectation: Observation = .undetermined
    private(set) package var lastClaim: Claim = .undetermined
    private(set) package var firstViolation: Int = -1
    private(set) package var firstUndetermined: Int = -1
    private(set) var mismatches: Int = 0
    private(set) var unknown: Int = 0
    private(set) package var summary: Summary = .noRequirements
    private(set) package var report: Report = .pending

    @Assumption var validBound: Bool { maximumRequirements >= 0 }

    package static func updateSummary(_ summary: Summary, observed: Observation, expecting expected: Observation) -> Summary {
        let matched = summary == .noRequirements ? Summary.metWithinScope : summary
        return summary == .failed ? .failed : (observed == .undetermined ? .undetermined
            : (observed != expected ? .failed : matched))
    }

    package static func safety(violation: Bool, fingerprintsOmitted: Bool) -> Observation {
        violation ? .violated : (fingerprintsOmitted ? .undetermined : .satisfied)
    }

    package static func goalObservation(reached: Bool, hasResult: Bool, fingerprintsOmitted: Bool) -> Observation {
        reached ? .satisfied : (!hasResult || fingerprintsOmitted ? .undetermined : .violated)
    }

    package static func expectedObservation(goal: Bool, explicit: Observation) -> Observation {
        explicit != .undetermined ? explicit : (goal ? .undetermined : .satisfied)
    }

    package static func claim(goal: Bool, observed: Observation) -> Claim {
        let knownGoal = observed == .satisfied ? Claim.reached : Claim.notReached
        let knownClaim = observed == .satisfied ? Claim.held : Claim.violated
        return observed == .undetermined ? .undetermined : (goal ? knownGoal : knownClaim)
    }

    /// Indices refer to the caller's name order. A negative index means no claim matches.
    package static func firstRank(_ target: Claim, in claims: [Claim]) -> Int {
        rankInRange(target, in: claims, from: 0, to: claims.count)
    }

    static func rankInRange(_ target: Claim, in claims: [Claim], from: Int, to: Int) -> Int {
        let middle = from + (to - from) / 2
        let left = from + 1 < to ? rankInRange(target, in: claims, from: from, to: middle) : -1
        return from == to ? -1 : (from + 1 == to ? (claims[from] == target ? from : -1)
            : (left >= 0 ? left : rankInRange(target, in: claims, from: middle, to: to)))
    }

    package static func chooseReport(firstViolation: Int, firstUndetermined: Int, deadlock: Deadlock, stateLimit: Bool) -> Report {
        let missing = firstUndetermined >= 0 ? Report.undeterminedClaim
            : (deadlock == .undetermined ? Report.undeterminedDeadlock : Report.held)
        let withoutViolation = deadlock == .present ? Report.deadlock : (stateLimit ? Report.stateLimit : missing)
        return firstViolation >= 0 ? .violated : withoutViolation
    }

    @Action mutating func record(observed: Observation, explicit: Observation, goal: Bool) throws {
        try #when(report == .pending && recorded < maximumRequirements)
        lastObservation = observed
        lastExplicit = explicit
        lastWasGoal = goal
        lastExpectation = Self.expectedObservation(goal: goal, explicit: explicit)
        lastClaim = Self.claim(goal: goal, observed: observed)
        if lastExpectation != .undetermined {
            selectedRequirements += 1
            summary = Self.updateSummary(summary, observed: observed, expecting: lastExpectation)
            if observed == .undetermined { unknown += 1 }
            if observed != .undetermined && observed != lastExpectation { mismatches += 1 }
        }
        recorded += 1
    }

    @Action mutating func finish() throws {
        try #when(report == .pending && recorded == maximumRequirements)
        firstViolation = Self.firstRank(Claim.violated, in: claims)
        firstUndetermined = Self.firstRank(Claim.undetermined, in: claims)
        report = Self.chooseReport(firstViolation: firstViolation, firstUndetermined: firstUndetermined,
            deadlock: deadlock, stateLimit: stateLimit)
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(report != .pending)
    }

    @Invariant var failedRequirementDecidesSummary: Bool {
        (summary == .failed) == (mismatches > 0)
    }
    @Invariant var missingObservationDecidesUnfailedSummary: Bool {
        (summary == .undetermined) == (unknown > 0 && mismatches == 0)
    }
    @Invariant var matchedRequirementsDecideSummary: Bool {
        (summary == .metWithinScope) == (selectedRequirements > 0 && mismatches == 0 && unknown == 0)
            && (summary == .noRequirements) == (selectedRequirements == 0)
            && selectedRequirements <= recorded && mismatches + unknown <= selectedRequirements
    }

    @Invariant var explicitExpectationsAndGoalObservations: Bool {
        recorded == 0 || ((lastExplicit != .undetermined ? lastExpectation == lastExplicit
            : (lastExpectation == .undetermined) == lastWasGoal)
            && (lastExplicit != .undetermined || lastWasGoal || lastExpectation == .satisfied)
            && (lastClaim == .reached) == (lastWasGoal && lastObservation == .satisfied)
            && (lastClaim == .notReached) == (lastWasGoal && lastObservation == .violated)
            && (lastClaim == .held) == (!lastWasGoal && lastObservation == .satisfied)
            && (lastClaim == .violated) == (!lastWasGoal && lastObservation == .violated)
            && (lastClaim == .undetermined) == (lastObservation == .undetermined))
    }

    func isFirstRank(_ rank: Int, for target: Claim) -> Bool {
        rank == -1 ? !claims.contains(target) : (rank >= 0 && rank < claims.count && claims[rank] == target
            && (0..<rank).allSatisfy { earlier in claims[earlier] != target })
    }

    @Invariant var firstFindingIsSelectedInNameOrder: Bool {
        report == .pending || (isFirstRank(firstViolation, for: Claim.violated)
            && isFirstRank(firstUndetermined, for: Claim.undetermined))
    }

    @Invariant var omittedSnapshotsWithholdSafetyProof: Bool {
        Self.safety(violation: true, fingerprintsOmitted: true) == .violated
            && Self.safety(violation: true, fingerprintsOmitted: false) == .violated
            && Self.safety(violation: false, fingerprintsOmitted: true) == .undetermined
            && Self.safety(violation: false, fingerprintsOmitted: false) == .satisfied
    }

    @Invariant var missingReachabilityWithholdsProof: Bool {
        Self.goalObservation(reached: true, hasResult: true, fingerprintsOmitted: true) == .satisfied
            && Self.goalObservation(reached: true, hasResult: true, fingerprintsOmitted: false) == .satisfied
            && Self.goalObservation(reached: false, hasResult: true, fingerprintsOmitted: true) == .undetermined
            && Self.goalObservation(reached: false, hasResult: false, fingerprintsOmitted: false) == .undetermined
            && Self.goalObservation(reached: false, hasResult: false, fingerprintsOmitted: true) == .undetermined
            && Self.goalObservation(reached: false, hasResult: true, fingerprintsOmitted: false) == .violated
    }

    @Invariant var completedReportHasPriority: Bool {
        let violation = claims.contains(Claim.violated)
        let missing = claims.contains(Claim.undetermined)
        return report == .pending || (recorded == maximumRequirements
            && (report == .violated) == violation
            && (report == .deadlock) == (!violation && deadlock == .present)
            && (report == .stateLimit) == (!violation && deadlock != .present && stateLimit)
            && (report == .undeterminedClaim) == (!violation && deadlock != .present && !stateLimit && missing)
            && (report == .undeterminedDeadlock) == (!violation && !stateLimit && !missing && deadlock == .undetermined)
            && (report == .held) == (!violation && !stateLimit && !missing && (deadlock == .absent || deadlock == .notSelected)))
    }
    @Temporal var terminates: TemporalProperty { .eventually(report != .pending) }
}
