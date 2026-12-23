@testable import SwiftTLA
import Testing

/// The check behind the built-in claim "every input leads to idle", run on the running model's own steps, and the
/// step guard it lets the runtime keep only for application runs.
struct SettleCheckTests {
    @Test("Inside steps that repeat for ever give the cycle, from a starting state back to the cycle's first state")
    func spinnerRunsForever() throws {
        let start = try Spinner.Machine.makeMachine()
        guard case .runsForever(let path, let cycleStart) = try Spinner.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("Spinner settled"); return }
        #expect(path.first?.action == nil)
        #expect(path.count - 1 - cycleStart == 3)
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        #expect(path.map(\.machine.state.turn) == [0, 1, 2, 0])
    }

    @Test("A countdown settles, and its longest run is its start")
    func countdownSettles() throws {
        let start = try BudgetCountdown.Machine.makeMachine(configuration: .init(start: 4))
        guard case .settles(let longest) = try BudgetCountdown.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("BudgetCountdown did not settle"); return }
        #expect(longest == 4)
    }

    @Test("A run longer than the guard is a finding, from the state the run starts at")
    func runPastTheGuard() throws {
        let limit = SystemScheduling.maximumInsideSteps()
        let start = try BudgetCountdown.Machine.makeMachine(configuration: .init(start: limit + 1))
        guard case .runsPastGuard(let path, let steps, let guardSteps) =
                try BudgetCountdown.Machine._checkSettling(from: [start], maximumStates: limit + 10)
        else { Issue.record("The run past the guard was not found"); return }
        #expect(steps == limit + 1)
        #expect(guardSteps == limit)
        #expect(path.count == 2)
        #expect(path.last?.machine.state.remaining == limit + 1)
    }

    @Test("The library's own run of a model has no guard: a run past it finishes")
    func unguardedRunFinishes() throws {
        let limit = SystemScheduling.maximumInsideSteps()
        var machine = try BudgetCountdown.Machine.makeMachine(configuration: .init(start: limit + 1))
        var guarded = machine
        #expect(throws: MachineRunError.stillRunning(steps: limit)) { try guarded.send(.go) }
        try machine.sendTakingOnlyOutcome(.go)
        #expect(machine.state.remaining == 0)
    }
}
