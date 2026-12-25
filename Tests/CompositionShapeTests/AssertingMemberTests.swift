@_spi(Checking) @testable import SwiftTLA
import Testing

@Suite("A member's turn that asserts runs in place, and a false assertion stops the program")
struct AssertingMemberTests {
    /// The turn is taken on the struct, not through the system machine: the member's machine has an in-place case for it.
    @Test func turnRunsInPlace() throws {
        var model = CountingAsserter()
        #expect(try CountingAsserter.Machine._authoredTurn(1, on: &model) == true)
        #expect(model.count == 1)
    }

    /// The holder's run takes two turns in place, where the assertion holds.
    @Test func trueAssertionsPass() {
        var model = HoldsAsserter()
        for _ in 0..<2 { #expect(model._turnList.contains { model._take($0) }) }
        #expect(model.asserter.count == 2)
    }

    #if os(macOS) || os(Linux)
    /// The third turn writes 3 and then asserts `count < 3`: the program stops there, in place, in every build.
    @Test func falseAssertionStops() async {
        await #expect(processExitsWith: .failure) {
            var model = HoldsAsserter()
            for _ in 0..<3 { _ = model._turnList.contains { model._take($0) } }
        }
    }

    /// A run to completion takes the asserting turn in place: the assertion holds, and the run ends.
    @Test func runToCompletionPassesATrueAssertion() throws {
        var machine = try SoloTrueAsserter.Machine.makeMachine()
        _ = try machine.runToCompletion(maximumSteps: 4)
        #expect(machine.state.log == [1])
    }

    /// Where the assertion is false, the run stops the program, where the machine path refused the step before.
    @Test func runToCompletionStopsAtAFalseAssertion() async {
        await #expect(processExitsWith: .failure) {
            var machine = try SoloFalseAsserter.Machine.makeMachine()
            _ = try? machine.runToCompletion(maximumSteps: 4)
        }
    }

    /// The check reports the assertion at the state the third turn starts from, as it does for the member alone.
    @Test func checkReportsTheAssertion() async {
        await #expect(processExitsWith: .success) {
            let result = try ReachabilityGraph.check(initialMachines: CountingAsserter.Machine.initialMachines(), maximumStates: 8)
            guard case .counterexample(let witness) = result else { preconditionFailure("expected a counterexample: \(result)") }
            precondition(witness.violations == [.invariant(.__pcal_assert_0)], "\(witness.violations)")
            precondition(witness.trace.count == 3, "\(witness.trace)")
        }
    }
    #endif
}
