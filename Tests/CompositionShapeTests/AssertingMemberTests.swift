@_spi(Checking) @testable import SwiftTLA
import Testing

@Suite("A member's turn that asserts runs in place, and a false assertion stops the program")
struct AssertingMemberTests {
    @Test("Reading a busy live value leaves its failing request at the head for the actual delivery")
    func observationDoesNotDeliver() throws {
        typealias Machine = _CheckedSubject<QueuedAsserter>
        var live = try Machine(configuredWith: .init())
        for _ in 0..<2 {
            _ = try live.send(.submit)
            #expect(try live._liveState.isIdle)
        }
        try live.step(.submit)
        let before = live.snapshot
        #expect(try !live._liveState.isIdle)
        #expect(try !live._liveState.isIdle)
        #expect(live.snapshot == before)
        let delivery = try #require(try live.actionCandidates().first { !Machine._isInput($0) })
        let failure = try #require(throws: MachineActionEvaluationFailure<Machine.Action>.self) {
            _ = try live.isIdle
        }
        #expect(failure.action == delivery)
        guard case .assertionFailed(let place, _) = failure.reason else {
            Issue.record("The third delivery must reach the receiver assertion")
            return
        }
        #expect(place.contains("AssertingMemberFixtures.swift:"))
        #expect(throws: failure) { try live.visitOutcomes(for: nil) { _ in true } }
        #expect(live.snapshot == before)

        // Selecting this queued delivery must surface the same assertion as the
        // checked row, including its exact source site. The request stays queued.
        #expect(throws: failure.reason) { try live.step(delivery) }
        #expect(live.snapshot == before)
        var generator = SeededRandom(seed: 17)
        #expect(throws: failure.reason) { try live.step(delivery, using: &generator) }
        #expect(live.snapshot == before)
    }

    /// The turn is taken on the struct, not through the system machine: the member's machine has an in-place case for it.
    @Test func turnRunsInPlace() throws {
        var model = CountingAsserter()
        #expect(try CountingAsserter._heldTake(1, on: &model, choices: nil, assertions: nil) == true)
        #expect(model.count == 1)
    }

    /// The holder's run takes two turns in place, where the assertion holds.
    @Test func trueAssertionsPass() {
        var model = HoldsAsserter()
        for _ in 0..<2 { #expect(model._turnList.contains { model._take($0) }) }
        #expect(model.asserter.count == 2)
    }

    @Test("A checked guard reports the probed action's assertion, even when the guard refuses")
    func checkedProbeReportsTarget() throws {
        let start = try ProbedAsserter(configuredWith: .init())
        let failure = try #require(throws: NativeMachineEvaluationError.self) { _ = try start.isEnabled(.target) }
        guard case .assertionFailed(let place, _) = failure else {
            Issue.record("The direct target must fail its assertion")
            return
        }
        #expect(place.contains("AssertingMemberFixtures.swift:"))
        #expect(throws: failure) { _ = try start.isEnabled(.inspect) }
    }

    #if os(macOS) || os(Linux)
    @Test("The same queued receiver stops at its authored assertion with or without a picker")
    func deliveryStopsAtItsAssertion() async throws {
        let picked = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try _CheckedSubject<QueuedAsserter>(configuredWith: .init())
            for _ in 0..<3 { _ = try machine.send(.submit) }
        }
        let strict = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try _CheckedSubject<QueuedAsserter>(configuredWith: .init())
            for _ in 0..<3 { _ = try machine.sendTakingOnlyOutcome(.submit) }
        }
        for output in [picked.standardErrorContent, strict.standardErrorContent] {
            let stderr = String(decoding: output, as: UTF8.self)
            #expect(!stderr.contains("assert failed at"), "\(stderr)")
            #expect(stderr.split(separator: "\n").contains {
                $0.contains("AssertingMemberFixtures.swift:") && $0.contains("assert failed")
            }, "\(stderr)")
        }
    }

    @Test("An enabledness probe inside an application action stops at the original assertion")
    func probeStopsAtItsAssertion() async throws {
        let exit = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ProbedAsserter(configuredWith: .init())
            _ = try machine.send(.inspect)
        }
        let stderr = String(decoding: exit.standardErrorContent, as: UTF8.self)
        #expect(!stderr.contains("assert failed at") && !stderr.contains("isEnabled(_:) failed"), "\(stderr)")
        #expect(stderr.split(separator: "\n").contains {
            $0.contains("AssertingMemberFixtures.swift:") && $0.contains("assert failed")
        }, "\(stderr)")
    }

    @Test("An owned turn behind a link reports on observation and traps on startup")
    func linkedOwnedTurnKeepsItsCaller() async throws {
        typealias Machine = _CheckedSubject<LinkedFailingTurn>
        let machine = try Machine(configuredWith: .init())
        let before = machine.snapshot
        let turn = Machine.Action._inside_worker(._inside_self(.advance))
        do {
            try machine.visitOutcomes(for: turn) { event in
                if case .step = event { Issue.record("The failed worker published a transition") }
                return true
            }
            Issue.record("The worker's first turn must fail after its child writes")
        } catch let failure as MachineActionEvaluationFailure<Machine.Action> {
            #expect(failure.action == turn)
            guard case .assertionFailed(let place, _) = failure.reason else { Issue.record("Wrong worker fault"); return }
            #expect(place.contains("AssertingMemberFixtures.swift:"))
        }
        #expect(machine.snapshot == before)

        let exit = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var start = try _CheckedSubject<LinkedFailingTurn>(configuredWith: .init())
            try MachineRun.run(&start, input: nil) { _, _ in }
        }
        let stderr = String(decoding: exit.standardErrorContent, as: UTF8.self)
        #expect(!stderr.contains("assert failed at"), "\(stderr)")
        #expect(stderr.split(separator: "\n").contains {
            $0.contains("AssertingMemberFixtures.swift:") && $0.contains("assert failed")
        }, "\(stderr)")
    }

    /// The third turn writes 3 and then asserts `count < 3`: the program stops there, in place, in every build.
    @Test func falseAssertionStops() async throws {
        let exit = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var model = HoldsAsserter()
            for _ in 0..<3 { _ = model._turnList.contains { model._take($0) } }
        }
        let stderr = String(decoding: exit.standardErrorContent, as: UTF8.self)
        #expect(stderr.split(separator: "\n").contains {
            $0.contains("AssertingMemberFixtures.swift:") && $0.contains("assert failed")
        }, "\(stderr)")
    }

    /// The check stops at `slots[2] = 1`, after the false assertion; the assertion was written out first, so the
    /// output names it as the cause.
    @Test func checkNamesTheAssertBeforeALaterTrap() async throws {
        let result = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = try ReachabilityGraph.check(initialMachines: GuardedWrite.initialMachines(), maximumStates: 8)
        }
        let output = String(decoding: result.standardErrorContent, as: UTF8.self)
        #expect(output.contains("SwiftTLA: assert failed at CompositionShapeTests/AssertingMemberFixtures.swift:"), "\(output)")
        let named = try #require(output.range(of: "SwiftTLA: assert failed"))
        let trapped = try #require(output.range(of: "Index out of range"))
        #expect(named.lowerBound < trapped.lowerBound)
    }

    /// The failure the check reports for a false assert that no claim checks: where it is, in this file.
    private func reportedAssert(_ check: () throws -> Void) throws -> String {
        do {
            try check()
        } catch {
            let text = "\(error)"
            #expect(text.contains("assert failed at CompositionShapeTests/AssertingMemberFixtures.swift:"), "\(text)")
            return text
        }
        Issue.record("The check passed")
        return ""
    }

    /// A false assert in a plain action fails the check at its line, rather than stopping the checker.
    @Test func actionAssertFailsTheCheck() throws {
        let text = try reportedAssert {
            _ = try ReachabilityGraph.check(initialMachines: AssertInAction.initialMachines(), maximumStates: 16)
        }
        #expect(text.contains("up"), "\(text)")
    }

    @Test func memberCallingStepReportsItsAssertion() throws {
        let start = try #require(try _CheckedSubject<AssertInWholeTurn>.initialMachines().first)
        _ = try reportedAssert { _ = try start.successors() }
    }

    @Test func validationAttributesTheFailureToTheWholeTurn() throws {
        let start = try #require(try _CheckedSubject<AssertInWholeTurn>.initialMachines().first)
        // The own part has no role component in the exported operation path.
        let advance = _CheckedSubject<AssertInWholeTurn>.Action._inside_self(.advance)
        #expect(try start.actionCandidates().contains(advance))
        #expect(try start.formalCall(for: advance) == FormalActionCall(name: "advance"))
        #expect(try start.isEnabled(.nudge))
        var seen: [_CheckedSubject<AssertInWholeTurn>.Action] = []
        do {
            try start.visitOutcomes(for: nil) { outcome in
                if case .step(let step) = outcome { seen.append(step.action) }
                return true
            }
            Issue.record("Expected an assertion failure at the enclosing turn")
        } catch let problem as MachineActionEvaluationFailure<_CheckedSubject<AssertInWholeTurn>.Action> {
            let action = problem.action
            let failure = problem.reason
            #expect(action == advance)
            guard case .assertionFailed = failure else { Issue.record("\(failure)"); return }
            seen.append(action)
        }
        #expect(seen == [.nudge, advance])
    }

    @Test func validationLiftsANestedFailureToItsHolder() throws {
        let start = try #require(try _CheckedSubject<HoldsFailingTurn>.initialMachines().first)
        var moves: [MachineStep<_CheckedSubject<HoldsFailingTurn>>] = []
        var failures: [_CheckedSubject<HoldsFailingTurn>.Action] = []
        do {
            try start.visitOutcomes(for: nil) { outcome in
                if case .step(let step) = outcome { moves.append(step) }
                return true
            }
            Issue.record("Expected an assertion failure at the enclosing turn")
        } catch let problem as MachineActionEvaluationFailure<_CheckedSubject<HoldsFailingTurn>.Action> {
            let action = problem.action
            let reason = problem.reason
            guard case .assertionFailed = reason else { Issue.record("\(reason)"); return }
            failures.append(action)
        }
        // The independent input commits first. A failing turn publishes no candidate.
        try #require(moves.map(\.action) == [.inspect])
        let inspected = try moves[0].successor._systemModelForStep()
        #expect(inspected.checked)
        #expect(inspected.worker.child.n == 0)
        let unchanged = try start._systemModelForStep()
        #expect(!unchanged.checked)
        #expect(unchanged.worker.child.n == 0)
        #expect(failures == [._inside_worker(._inside_self(.advance))])
        let calls = try failures.map { try start.formalCall(for: $0) }
        #expect(calls == [FormalActionCall(name: "worker_advance")])
    }

    /// An app that sends the action past its false assert stops there, on the machine's own path too.
    @Test func appStopsAtAFalseActionAssert() async throws {
        let exit = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try AssertInAction(configuredWith: .init())
            for _ in 0..<3 { _ = try? machine.send(.up) }
        }
        let stderr = String(decoding: exit.standardErrorContent, as: UTF8.self)
        #expect(stderr.split(separator: "\n").contains {
            $0.contains("AssertingMemberFixtures.swift:") && $0.contains("assert failed")
        }, "\(stderr)")
    }

    /// The check reports the assertion at the state the third turn starts from, as it does for the member alone.
    @Test func checkReportsTheAssertion() async {
        await #expect(processExitsWith: .success) {
            let result = try ReachabilityGraph.check(initialMachines: CountingAsserter.initialMachines(), maximumStates: 8)
            guard case .counterexample(let witness) = result else { preconditionFailure("expected a counterexample: \(result)") }
            precondition(witness.violations == [.invariant(.__pcal_assert_0)], "\(witness.violations)")
            precondition(witness.trace.count == 3, "\(witness.trace)")
        }
    }
    #endif
}
