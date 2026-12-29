@_spi(Checking) @testable import SwiftTLA
import Testing

struct CheckVerdictModelTests {
    @Test("the first failing claim and the report priority agree with the checking contract")
    func reportsPriorities() throws {
        let claimSets: [[CheckVerdict.Claim]] = [[], [.held, .notReached], [.held, .undetermined],
            [.undetermined, .violated, .violated], [.reached, .held]]
        for claims in claimSets {
            for deadlock in CheckVerdict.Deadlock.allCases {
                for stateLimit in [false, true] {
                    let firstViolation = claims.firstIndex(of: .violated)
                    let firstUndetermined = claims.firstIndex(of: .undetermined)
                    #expect(CheckVerdict.firstRank(.violated, in: claims) == (firstViolation ?? -1))
                    #expect(CheckVerdict.firstRank(.undetermined, in: claims) == (firstUndetermined ?? -1))
                    let expected: CheckVerdict.Report = if firstViolation != nil { .violated }
                        else if deadlock == .present { .deadlock }
                        else if stateLimit { .stateLimit }
                        else if firstUndetermined != nil { .undeterminedClaim }
                        else if deadlock == .undetermined { .undeterminedDeadlock }
                        else { .held }
                    let config = CheckVerdict.Configuration(maximumRequirements: 0, claims: claims,
                        deadlock: deadlock, stateLimit: stateLimit)
                    var machine = try CheckVerdict.makeMachine(configuration: config)
                    try machine.send(.finish)
                    #expect(machine.report == expected)
                    #expect(machine.firstViolation == (firstViolation ?? -1))
                    #expect(machine.firstUndetermined == (firstUndetermined ?? -1))
                    #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
                }
            }
        }
    }

    @Test("a failed requirement remains decisive, even when other observations are undetermined")
    func selectionAgreement() throws {
        let reports: [CheckVerdict.Observation] = [.satisfied, .violated, .undetermined]
        for first in reports {
            for second in reports {
                for third in reports {
                    let values = [first, second, third]
                    var machine = try CheckVerdict.makeMachine(configuration: .init(maximumRequirements: values.count,
                        claims: [], deadlock: .notSelected, stateLimit: false))
                    for value in values { try machine.send(.record(observed: value, explicit: .satisfied, goal: false)) }
                    let expected: CheckVerdict.Summary = values.contains(.violated) ? .failed
                        : (values.contains(.undetermined) ? .undetermined : .metWithinScope)
                    #expect(machine.summary == expected)
                    #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
                }
            }
        }
        let report = try CheckRequest<CheckVerdict>("verdicts", configuration: .init(maximumRequirements: 3,
            claims: [.undetermined, .violated], deadlock: .present, stateLimit: true),
            checking: Set(CheckVerdict.Property.allCases), deadlock: nil).checkReport(maximumStates: 10_000)
        #expect(report.selectionSummary == .metWithinScope)
    }

    @Test("an informational goal does not make the requirements fail and a later equal finding is not first")
    func rejectsWrongSelection() throws {
        let configuration = CheckVerdict.Configuration(maximumRequirements: 1, claims: [.violated, .violated],
            deadlock: .notSelected, stateLimit: false)
        var machine = try CheckVerdict.makeMachine(configuration: configuration)
        try machine.send(.record(observed: .violated, explicit: .undetermined, goal: true))
        #expect(machine.summary == .noRequirements)
        #expect(machine.lastClaim == .notReached)
        #expect(machine.selectedRequirements == 0)
        try machine.send(.finish)
        #expect(machine.satisfies(.firstFindingIsSelectedInNameOrder))
        let corrupted = machine.replacing(firstViolation: 1)
        #expect(!corrupted.satisfies(.firstFindingIsSelectedInNameOrder))
        #expect(!corrupted.satisfiesAll)
        #expect(try corrupted.violatedInvariants(checking: [.firstFindingIsSelectedInNameOrder], atLevel: 1)
            == [.firstFindingIsSelectedInNameOrder])
    }

    @Test("a concrete safety violation is decisive even if fingerprints omitted snapshots")
    func safetyEvidence() {
        #expect(CheckVerdict.safety(violation: true, fingerprintsOmitted: true) == .violated)
        #expect(CheckVerdict.safety(violation: true, fingerprintsOmitted: false) == .violated)
        #expect(CheckVerdict.safety(violation: false, fingerprintsOmitted: true) == .undetermined)
        #expect(CheckVerdict.safety(violation: false, fingerprintsOmitted: false) == .satisfied)
        #expect(CheckVerdict.goalObservation(reached: true, hasResult: true, fingerprintsOmitted: true) == .satisfied)
        #expect(CheckVerdict.goalObservation(reached: false, hasResult: true, fingerprintsOmitted: true) == .undetermined)
        #expect(CheckVerdict.goalObservation(reached: false, hasResult: true, fingerprintsOmitted: false) == .violated)
        #expect(CheckVerdict.expectedObservation(goal: true, explicit: .undetermined) == .undetermined)
        #expect(CheckVerdict.expectedObservation(goal: false, explicit: .undetermined) == .satisfied)
        #expect(CheckVerdict.expectedObservation(goal: true, explicit: .violated) == .violated)
    }
}

private extension CheckVerdict {
    func replacing(firstViolation firstViolationValue: Int? = nil) -> Self {
        Self(maximumRequirements: maximumRequirements, claims: claims, deadlock: deadlock,
            stateLimit: stateLimit, recorded: recorded, selectedRequirements: selectedRequirements,
            lastObservation: lastObservation, lastExplicit: lastExplicit, lastWasGoal: lastWasGoal,
            lastExpectation: lastExpectation, lastClaim: lastClaim,
            firstViolation: firstViolationValue ?? firstViolation, firstUndetermined: firstUndetermined,
            mismatches: mismatches, unknown: unknown, summary: summary, report: report)
    }
}
