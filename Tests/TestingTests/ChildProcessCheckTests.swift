@testable import CheckFixtures
import SwiftTLATesting
import Testing

private let receipt = "x"

/// `#check` runs the model in a child process and returns its full report: a model that holds passes with its counts,
/// a finding fails with the report's text and still returns the report with the trace to the finding, and a crash in
/// the author's code returns a report that names what was running and the trace to it.
@Suite("A model check in a child process returns the full report")
struct ChildProcessCheckTests {
    @Test("nested Snapshot and Subject belong to the author throughout storage and projection")
    func nestedRecord() async throws {
        let selected = Notebook.Subject(edition: 1)
        let type: Notebook.Type = Notebook._checkerSubject
        var model = try type.init(configuredWith: .init())
        try model.send(.add)
        #expect(model.seen == [Notebook.Snapshot(id: selected.edition)])
        let report = try await #check(Notebook.self)
        #expect(report.outcome == .held)
        #expect(report.claims == ["valid": .held])
        #expect(report.distinctStates == 2)
        #expect(report.transitions == 1)
    }

    @Test("a model whose invariant holds passes and reports its three states")
    func holds() async throws {
        let report = try await #check(CyclingCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        #expect(report.transitions == 3)
        #expect(report.depth == 3)
        #expect(report.claims == ["belowThree": .held])
        #expect(report.claimsHeld == ["belowThree"])
        #expect(report.claimsLeftOut.isEmpty)
        #expect(report.constraintsApplied.isEmpty)
        #expect(report.fairnessAssumed == [])
        #expect(report.maximumStates == 1_000_000)
        #expect(report.trace == nil)
    }

    @Test("a model with state and no steps is checked on its starting states, and a start is no deadlock")
    func startingStatesOnly() async throws {
        let report = try await #check(StartingStatesOnly.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
        #expect(report.transitions == 0)
        #expect(report.depth == 1)
        #expect(report.claimsHeld == ["positive"])
    }

    @Test("a model that only has to pass needs no assertion on the report")
    func holdsWithoutAssertions() async throws {
        try await #check(CyclingCounter.self)
    }

    @Test("the report names the constraints and the fairness the search used")
    func constraintsAndFairness() async throws {
        let report = try await #check(ConstrainedCyclingCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        #expect(report.constraintsApplied == ["belowFive", "changes"])
        #expect(report.fairnessAssumed?.count == 1)
        #expect(report.fairnessAssumed?.first?.hasPrefix("weak ") == true)
        #expect(report.fairnessAssumed?.first?.contains("advance") == true)
    }

    @Test("a renamed fairness group is selected by its Swift key path")
    func renamedFairness() async throws {
        let report = try await #check(RenamedFairnessProfile.self, fairness: \.noProgressAssumption)
        #expect(report.outcome == .held)
        #expect(RenamedFairnessProfile._formalFairnessGroupNames == ["NoProgressAssumption"])
        #expect(report.fairnessAssumed == [])
    }

    @Test("a claim that claims: leaves out is not evaluated: its division by zero never runs")
    func selectionSkipsOtherClaims() async throws {
        let report = try await #check(DividingCounter.self, claims: \.belowThree)
        #expect(report.outcome == .held)
        #expect(report.claims == ["belowThree": .held])
        #expect(report.claimsLeftOut == ["dividesEvenly"])
        #expect(report.distinctStates == 3)
    }

    @Test("The second selected invariant traps at its own declaration on the initial state")
    func selectedInvariantTrap() async throws {
        let site = try #require(DividingCounter.authoredInvariantLocations[.dividesEvenly])
        #expect(site.fileID.hasSuffix("ChildProcessCheckFixtures.swift"))
        #expect(site.line > 0 && site.column > 0)
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(DividingCounter.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("DividingCounter crashed in invariant dividesEvenly at ") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected a division by zero")
            return
        }
        #expect(crash.during == "invariant dividesEvenly at \(site)")
        #expect(report?.trace == nil)
        #expect(report?.claims["belowThree"] == .undetermined)
        #expect(report?.claims["dividesEvenly"] == .undetermined)
    }

    @Test("A holder's invariant trap preserves the predecessor of the failing arrival")
    func arrivalInvariantTrap() async throws {
        let site = try #require(ArrivalInvariantTrap._checkerSubject.authoredInvariantLocations[.positiveShare])
        #expect(site.fileID.hasSuffix("ChildProcessCheckFixtures.swift"))
        #expect(site.line > 0 && site.column > 0)
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ArrivalInvariantTrap.self, claims: \.positiveShare)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("ArrivalInvariantTrap crashed in invariant positiveShare at ") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected a division by zero")
            return
        }
        #expect(crash.during == "invariant positiveShare at \(site)")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "advance"])
        #expect(report?.claims["positiveShare"] == .undetermined)
    }

    @Test("a member of the model that is not a claim fails the check with its name")
    func selectionRejectsNonClaim() async throws {
        try await withKnownIssue {
            _ = try await #check(DividingCounter.self, claims: \.value)
        } matching: { issue in
            issue.error is CheckReportUnavailable
                || issue.comments.contains { $0.rawValue.contains("`value` is not a claim of DividingCounter") }
        }
    }

    @Test("#check throws only CheckReportUnavailable, which a catch reads without a cast")
    func checkThrowsItsOneError() async {
        await withKnownIssue {
            do throws(CheckReportUnavailable) {
                _ = try await #check(DividingCounter.self, claims: \.value)
            } catch {
                let unavailable: CheckReportUnavailable = error
                #expect(unavailable.model == "DividingCounter")
            }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("`value` is not a claim of DividingCounter") }
        }
    }

    @Test("a model with no process never stops: a state with no possible step is no finding")
    func noProcessNeverStops() async throws {
        let report = try await #check(RunningOut.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        #expect(report.trace == nil)
    }

    @Test("a process that reaches its end has finished: its end is no stop")
    func finishedProcess() async throws {
        let report = try await #check(FinishingVisit.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
    }

    @Test("a wired model whose process finishes is not stopped")
    func finishedWiredProcess() async throws {
        let report = try await #check(FinishingVisitSystem.self)
        #expect(report.outcome == .held)
        // A press can occur before arrival, between arrival and departure,
        // or after departure. The visit drops its output in every ordering.
        #expect(report.distinctStates == 6)
        #expect(report.transitions == 7)
    }

    @Test("a wired model whose process cannot finish is stopped")
    func stuckWiredProcess() async throws {
        var stopped: CheckReport?
        try await withKnownIssue {
            stopped = try await #check(StuckVisitSystem.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("StuckVisitSystem stopped:") }
        }
        #expect(stopped?.outcome == .stopped)
        #expect(stopped?.trace?.steps.last?.state["visit.visits"] == "1")
    }

    @Test("a process that has not finished, where no step can run, is a finding with the trace to it")
    func stuckProcess() async throws {
        var stopped: CheckReport?
        try await withKnownIssue {
            stopped = try await #check(StuckVisit.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("StuckVisit stopped:") }
        }
        #expect(stopped?.outcome == .stopped)
        #expect(stopped?.trace?.steps.count == 2)
        #expect(stopped?.trace?.steps.last?.state["visits"] == "1")
    }

    @Test("a violated invariant fails with the report's text and returns the trace from the checker's own search")
    func invariantViolation() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(OvershootingCounter.self)
        } matching: { issue in
            issue.comments.contains { comment in
                comment.rawValue.hasPrefix("OvershootingCounter violated belowThree.")
                    && comment.rawValue.contains("3. advance: value: 2 → 3")
            }
        }
        #expect(report?.outcome == .violated("belowThree"))
        #expect(report?.claimsHeld.isEmpty == true)
        #expect(report?.trace?.steps.map(\.action) == [nil, "advance", "advance", "advance"])
        #expect(report?.trace?.steps.last?.state == ["value": "3"])
        #expect(report?.trace?.cycleStart == nil)
    }

    @Test("a failing temporal claim returns its behavior: the steps to a cycle and the cycle, marked")
    func livenessCycle() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(AlternatingCounter.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("repeat forever") }
        }
        #expect(report?.outcome == .violated("reachesTwo"))
        let trace = try #require(report?.trace)
        let start = try #require(trace.cycleStart)
        #expect(trace.steps.count > start + 1)
        #expect(trace.steps.last?.state == trace.steps[start].state)
        #expect(trace.steps.dropFirst().allSatisfy { $0.action == "advance" })
        #expect(report?.claims["reachesOne"] == .reached)
        #expect(report?.witnesses["reachesOne"]?.steps.last?.state == ["count": "1"])
    }

    @Test("an overflow in an action returns a crash report that names the action and the state it started from")
    func overflow() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(OverflowingCounter.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("OverflowingCounter crashed in action increment") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "action increment")
        #expect(report?.distinctStates == nil)
        #expect(report?.transitions == nil)
        #expect(report?.trace?.steps.count == 1)
        #expect(report?.trace?.steps.first?.action == nil)
    }

    @Test("a late overflow names the source and preserves the actual three increments")
    func lateFailure() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(LateOverflow.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("LateOverflow crashed in action increment") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected an overflow, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "action increment")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "increment", "increment", "increment"])
        #expect(path.steps.map { $0.state["count"] } == (0...3).map { String(Int.max - 3 + $0) })
    }

    @Test("An action constraint preserves the admitted second choice during streaming admission")
    func bufferedOverflow() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(BufferedOverflow.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("BufferedOverflow crashed in action increment") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow")
            return
        }
        #expect(crash.during == "action increment")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "increment"])
        #expect(path.steps.map { $0.state["count"] } == [String(Int.max - 1), String(Int.max)])
    }

    @Test("The replay receipt cannot shadow a name in the original configuration")
    func configuredDivision() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ConfiguredDivision.self, configuration: .init(stride: receipt.count))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("ConfiguredDivision crashed in action increment") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected a division by zero")
            return
        }
        #expect(crash.during == "action increment")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "increment"])
        #expect(path.steps.map { $0.state["count"] } == ["0", "1"])
    }

    @Test("An input domain trap after a refusal cannot be attributed to the previous action")
    func failingInputDomain() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(FailingInputDomain.self, configuration: .init(upper: 0))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("FailingInputDomain crashed") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an invalid range")
            return
        }
        #expect(crash.message?.contains("Range requires lowerBound <= upperBound") == true)
        let path = try #require(report?.trace)
        #expect(path.steps.map { $0.state["value"] } == ["0"])
        #expect(crash.during == "enumerating actions")
    }

    @Test("An owner input domain trap after a successful binding still points at the expanding source")
    func failingOwnerInputDomain() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(FailingOwnerInputDomain.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("FailingOwnerInputDomain crashed") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an invalid range on the second source")
            return
        }
        #expect(crash.message?.contains("Range requires lowerBound <= upperBound") == true)
        #expect(crash.during == "enumerating actions")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "advance"])
    }

    @Test("An arrival constraint trap retains the predecessor admitted in the original child")
    func arrivalConstraintTrap() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ArrivalConstraintTrap.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("ArrivalConstraintTrap crashed in the state constraint") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected a division by zero")
            return
        }
        #expect(!crash.signal.isEmpty)
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "increment"])
        #expect(path.steps.map { $0.state["value"] } == ["0", "1"])
    }

    @Test("a fault aborts startup even with valid choices before or after it")
    func firstFaultAtStart() async throws {
        for order in [[0, 1], [1, 0], [1, 0, 2]] {
            let selected = try BranchingStart(
                validating: .init(order: order, divisor: 1, quotient: 1), configuredWith: .init(order: order))
            #expect(selected.divisor == 1 && selected.quotient == 1)
        }
        let offered = try BranchingStart.initialMachines(configuration: .init(order: [2, 1, 2]))
        #expect(offered.map(\.divisor) == [2, 1])
        let safe = try await #check(BranchingStart.self, configuration: .init(order: [2]))
        #expect(safe.outcome == .held)
        #expect(safe.claims["nonUnit"] == .held)
        #expect(safe.distinctStates == 1 && safe.transitions == 0)
        try await expectStartupCrash("[0/2]") {
            try await #check(BranchingStart.self, configuration: .init(order: [0, 1]))
        }
        try await expectStartupCrash("[1/2]") {
            try await #check(BranchingStart.self, configuration: .init(order: [1, 0]))
        }
        try await expectStartupCrash("[1/3]") {
            try await #check(BranchingStart.self, configuration: .init(order: [1, 0, 2]))
        }
    }

    private func expectStartupCrash(_ prefix: String, _ run: () async throws -> CheckReport) async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await run()
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("BranchingStart crashed in building the initial states") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "building the initial states \(prefix)")
        #expect(crash.signal == "SIGTRAP" || crash.signal == "SIGILL")
        if _isDebugAssertConfiguration() || crash.message != nil {
            #expect(crash.message?.lowercased().contains("division by zero") == true)
        }
        #expect(report?.distinctStates == nil)
        #expect(report?.transitions == nil)
        #expect(report?.depth == nil)
        #expect(report?.trace == nil)
        #expect(report?.claims["nonUnit"] == .undetermined)
    }

    @Test("a model whose own init traps is reported as a crash while building the starting states, not started")
    func trappingInit() async throws {
        let start = try #require(TrappingStart.initialMachines(configuration: .init(length: 3)).first)
        #expect(start.doubled == [2, 4, 6])

        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(TrappingStart.self, configuration: .init(length: 0))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("TrappingStart crashed in building the initial states") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "building the initial states")
        #expect(crash.signal == "SIGTRAP" || crash.signal == "SIGILL")
        if _isDebugAssertConfiguration() || crash.message != nil {
            #expect(crash.message?.contains("Range requires lowerBound <= upperBound") == true)
        }
        #expect(report?.distinctStates == nil)
    }

    @Test("a missing dictionary key names the action's arguments and what Swift said, at the author's line")
    func missingKey() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(TicketOffice.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("TicketOffice crashed in action sell(seat: 3)") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "action sell(seat: 3)")
        #expect(crash.message?.contains("Unexpectedly found nil") == true)
        #expect(crash.file?.hasSuffix("ChildProcessCheckFixtures.swift") == true)
        #expect(crash.line != nil)
        #expect(report?.claims.isEmpty == true)
    }

    @Test("a model with members is checked as its system of members")
    func wiredModel() async throws {
        // No member has a process, so the last state, where nothing is left to do, is no stop.
        let report = try await #check(Doorbell.self)
        #expect(report.outcome == .held)
        #expect(report.claims["litOnlyAfterPress"] == .held)
        // Before and after the press: the ring lights the lamp inside the press's step.
        #expect(report.distinctStates == 2)

        let selected = try await #check(Doorbell.self, claims: \.litOnlyAfterPress)
        #expect(selected.outcome == .held)
        #expect(selected.claims["litOnlyAfterPress"] == .held)
    }

    #if compiler(>=6.3)
    @Test("a test parameter supplies the configuration and state limit in each child", arguments: [1, 2])
    func parameterized(_ cap: Int) async throws {
        let leaf = try await #check(BoundedUnitCounter.self, configuration: .init(limit: cap), maximumStates: cap + 2)
        #expect(leaf.outcome == .held)
        #expect(leaf.maximumStates == cap + 2)
        #expect(leaf.distinctStates == cap + 1)

        let holder = try await #check(LimitedDoorbell.self, configuration: .init(presses: cap), claims: \.litNoMoreThanPressed)
        #expect(holder.claims == ["litNoMoreThanPressed": .held])
        #expect(holder.distinctStates == cap + 1)
    }
    #endif

    @Test("a model with members is checked with its own configuration")
    func configuredWiredModel() async throws {
        let one = try await #check(LimitedDoorbell.self, configuration: .init(presses: 1))
        #expect(one.outcome == .held)
        #expect(one.claims["litNoMoreThanPressed"] == .held)
        #expect(one.distinctStates == 2)

        let two = try await #check(LimitedDoorbell.self, configuration: .init(presses: 2))
        #expect(two.outcome == .held)
        #expect((two.distinctStates ?? 0) > (one.distinctStates ?? 0))
    }
}
