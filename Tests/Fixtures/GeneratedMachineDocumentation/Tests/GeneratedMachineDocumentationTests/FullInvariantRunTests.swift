import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import Testing

/// A client assertion for an exhaustive graph from one exact start and with no search constraints.
struct FullInvariantRun<Machine: StateMachine> {
    enum Mismatch: String, Equatable, Sendable {
        case selection = "The selected invariant set differs."
        case expectedViolation = "The invocation expected a violation."
        case projected = "The invocation used a VIEW."
        case comparison = "The invocation did not compare complete snapshots for equality."
        case region = "The invocation differs from the declared search region."
        case incomplete = "The invocation did not exhaust the graph."
        case unestablished = "One or more selected invariants did not hold."
    }

    let start: Machine
    let invariants: Set<Machine.Property>
    let maximumStates: Int

    func mismatch(in report: CheckReport<Machine>) -> Mismatch? {
        let scope = report.coverage
        guard !invariants.isEmpty, invariants.isSubset(of: Set(Machine.invariantProperties)),
              report.checking.properties == invariants, Set(scope.propertyResults.keys) == invariants,
              scope.deadlockResult == nil, scope.postconditionResult == nil, scope.publicActions.isEmpty
        else { return .selection }
        guard scope.propertyResults.values.allSatisfy({ $0.expected == .satisfied }) else {
            return .expectedViolation
        }
        guard scope.searchIdentity == .fullSnapshot else { return .projected }
        guard scope.stateComparison == .exact else { return .comparison }
        guard scope.context.startingSelection == .currentSnapshot,
              scope.context.configurationDescription == start.configurationForReport,
              report.startingSnapshots == [start.snapshot], scope.maximumStates == maximumStates,
              !scope.context.hasActionConstraint, scope.context.hasStateConstraint != true
        else { return .region }
        guard scope.stopReason != .stateLimit else { return .incomplete }
        guard scope.stopReason == .exhausted,
              scope.propertyResults.values.allSatisfy({ $0.observed == .satisfied })
        else { return .unestablished }
        guard let traversal = scope.context.traversal, traversal.initialIdentities == 1,
              !traversal.checkingContextAccess.readsRegisters, !traversal.checkingContextAccess.readsLevel,
              !traversal.checkingContextAccess.registerMutationMayRead,
              traversal.exclusions.initialStateCandidates == 0,
              traversal.exclusions.successorStateCandidates == 0,
              traversal.exclusions.actionCandidates == 0
        else { return .region }
        return nil
    }
}

func requireDraftSaveInvariants(_ report: CheckReport<DraftSave.Machine>,
                                scope: FullInvariantRun<DraftSave.Machine>,
                                sourceLocation: SourceLocation = #_sourceLocation) {
    guard let mismatch = scope.mismatch(in: report) else { return }
    var location = sourceLocation
    var message = "\(mismatch.rawValue) \(report.coverage.oneLineSummary)"
    if case .counterexample(let witness) = report.outcome {
        if let source = witness.invariantLocation(for: .truthfulBadge) {
            let file = URL(fileURLWithPath: source.file).lastPathComponent
            let id = source.fileID.contains("/") ? source.fileID : "GeneratedMachineDocumentation/\(file)"
            location = SourceLocation(fileID: id, filePath: source.file,
                                      line: source.line, column: source.column)
        }
        if let arrival = witness.transitions.last {
            let previous = arrival.before.state
            let current = arrival.after.state
            if previous.looksSaved != current.looksSaved {
                message += " \(String(describing: arrival.action)) changed looksSaved from \(previous.looksSaved) to \(current.looksSaved)."
            }
        }
    }
    Issue.record(Comment(rawValue: message), sourceLocation: location)
}

struct FullInvariantRunTests {
    @Test("An omitted rule or a capped search cannot satisfy a full-snapshot invariant assertion")
    func rejectsOmittedAndCappedRuns() throws {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        let selected: Set<DraftSave.Machine.Property> = [.truthfulBadge]
        let scope = FullInvariantRun(start: start, invariants: selected, maximumStates: 2_048)
        let omitted = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 2_048, stateComparison: .exact)
        #expect(scope.mismatch(in: omitted) == .selection)

        let cappedScope = FullInvariantRun(start: start, invariants: selected, maximumStates: 1)
        let capped = try start.checkReport(properties: selected, checkDeadlock: false, maximumStates: 1, stateComparison: .exact)
        #expect(cappedScope.mismatch(in: capped) == .incomplete)
        #expect(scope.mismatch(in: capped) == .region)
    }

    @Test("An exhausted VIEW run or expected violation cannot satisfy a full-snapshot invariant assertion")
    func rejectsProjectedAndExpectedViolationRuns() throws {
        typealias Machine = ViewedHistoryReport.Machine
        let scope = try FullInvariantRun(start: Machine.makeMachine(), invariants: [.historyBelowTwo], maximumStates: 3)
        let projected = try Machine.ValidationScenario.run("phaseOnly", checking: [.historyBelowTwo],
            deadlock: nil, view: .phaseKey).checkReport(maximumStates: 3)
        #expect(projected.coverage.stopReason == .exhausted)
        #expect(scope.mismatch(in: projected) == .projected)

        let expected = try Machine.ValidationScenario.run("expectedDefect", checking: [],
            expectingViolations: [.historyBelowTwo], deadlock: nil).checkReport(maximumStates: 3)
        #expect(expected.coverage.selectionSummary == .metWithinScope)
        #expect(scope.mismatch(in: expected) == .expectedViolation)
    }

    @Test("An otherwise matching full-snapshot fingerprint search cannot satisfy an exact invariant assertion")
    func rejectsFingerprintComparison() throws {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        let selected: Set<DraftSave.Machine.Property> = [.truthfulBadge]
        let limit = 2_048
        let scope = FullInvariantRun(start: start, invariants: selected, maximumStates: limit)
        let exact = try start.checkReport(properties: selected, checkDeadlock: false, maximumStates: limit, stateComparison: .exact)
        let hashed = try start.checkReport(properties: selected, checkDeadlock: false, maximumStates: limit, stateComparison: .fingerprint64)
        #expect(scope.mismatch(in: exact) == nil)
        #expect(hashed.coverage.stopReason == exact.coverage.stopReason)
        #expect(hashed.coverage.searchIdentity == exact.coverage.searchIdentity)
        #expect(hashed.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied)
        #expect(scope.mismatch(in: hashed) == .comparison)
    }
}
