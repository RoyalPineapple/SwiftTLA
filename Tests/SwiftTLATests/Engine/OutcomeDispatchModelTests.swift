@testable import SwiftTLA
import Testing

struct OutcomeDispatchModelTests {
    @Test("every alternative is visited and the verdict matches its independent count", arguments: 0...4)
    func checksAlternatives(count: Int) throws {
        let scenario = CheckRequest<OutcomeDispatch.Machine>("alternatives", configuration: .init(alternatives: count),
            checking: Set(OutcomeDispatch.Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 1000)
        #expect(graph.safetyViolations.isEmpty)
        let terminal = graph.transitions.keys.map(\.state).filter { $0.phase == .done }
        #expect(!terminal.isEmpty)
        for state in terminal {
            let expected: OutcomeDispatch.Verdict = state.failures > 0 ? .failed : (count == 0 ? .missing : (count == 1 ? .one : .ambiguous))
            #expect(state.outcome == expected)
        }
    }

    @Test("only the earliest failing alternative can be reported")
    func rejectsLaterFailure() throws {
        let configuration = OutcomeDispatch.Configuration(alternatives: 3)
        var machine = try OutcomeDispatch.Machine.makeMachine(configuration: configuration)
        try machine.send(.visit(succeeds: false))
        try machine.send(.visit(succeeds: true))
        try machine.send(.visit(succeeds: false))
        try machine.send(.finish)
        #expect(machine.state.firstFailure == 1)
        var wrong = machine.state
        wrong.firstFailure = 3
        let corrupted = OutcomeDispatch.Machine._machineForRefinement(wrong, configuration: configuration)
        #expect(try corrupted.violatedInvariants(checking: [.firstFailureWasVisited], atLevel: 1) == [.firstFailureWasVisited])
    }

    @Test("the first failure takes precedence over any number of successes")
    func checksPriority() throws {
        for count in 0...3 {
            for failures in 0...3 {
                let expected: OutcomeDispatch.Verdict = failures != 0 ? .failed : (count == 0 ? .missing : (count == 1 ? .one : .ambiguous))
                #expect(OutcomeDispatch.classify(successes: count, failures: failures) == expected)
            }
        }
        let failure = NativeMachineEvaluationError.divisionByZero
        #expect(throws: failure) {
            try _NativeSendOutcome<Int>.collect { visit in visit(1); visit(2); return [failure] }
        }
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try _singleNativeOutcome([1, 2], missing: .noMatchingSuccessor(reason: "TODO-REASON"), ambiguous: .ambiguousAction)
        }
        #expect(try _singleNativeOutcome([1], missing: .noMatchingSuccessor(reason: "TODO-REASON"), ambiguous: .ambiguousAction) == 1)
    }
}
