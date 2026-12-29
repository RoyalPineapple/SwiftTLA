@testable import SwiftTLA
import Testing

struct OutcomeDispatchModelTests {
    @Test("Any prefix of distinct successes can fault, only the complete prefix can commit", arguments: 0...4)
    func checksAlternatives(count: Int) throws {
        let scenario = CheckRequest<OutcomeDispatch>("alternatives", configuration: .init(alternatives: count),
            checking: Set(OutcomeDispatch.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 1000)
        #expect(graph.safetyViolations.isEmpty)
        // Each success prefix can keep visiting or end on a fault. Only one scan reaches finish.
        #expect(graph.transitions.count == 2 * count + 2)
        var failuresAt = Set<Int>()
        var completed = 0
        for snapshot in graph.transitions.keys {
            let state = snapshot
            switch state.phase {
            case .visiting:
                #expect(state.observations.allSatisfy { $0 })
            case .failed:
                let position = state.observations.count
                failuresAt.insert(position)
                #expect(state.observations == Array(repeating: true, count: position - 1) + [false])
            case .done:
                completed += 1
                let expected: OutcomeDispatch.Verdict = count == 0 ? .missing : (count == 1 ? .one : .ambiguous)
                #expect(state.observations == Array(repeating: true, count: count))
                #expect(state.outcome == expected)
            }
        }
        #expect(completed == 1)
        #expect(failuresAt == Set(1..<(count + 1)))
    }

    @Test("A fault after ambiguity closes dispatch before a later answer")
    func rejectsLaterFailure() throws {
        let configuration = OutcomeDispatch.Configuration(alternatives: 4)
        var machine = try OutcomeDispatch.makeMachine(configuration: configuration)
        try machine.send(.visit(succeeds: true))
        try machine.send(.visit(succeeds: true))
        try machine.send(.visit(succeeds: false))
        let stopped = machine.snapshot
        #expect(stopped.phase == .failed)
        #expect(stopped.observations == [true, true, false])
        for late in [true, false] {
            #expect(throws: GeneratedMachineError.self) { _ = try machine.send(.visit(succeeds: late)) }
        }
        #expect(throws: GeneratedMachineError.self) { _ = try machine.send(.finish) }
        #expect(machine.snapshot == stopped)

        // Saturation hides this extra success from the counter. The observed prefix still exposes it.
        var wrongObservations = machine.observations
        wrongObservations.append(true)
        let corrupted = machine.replacing(observations: wrongObservations)
        #expect(try corrupted.violatedInvariants(checking: [.firstFaultEndsTheScan], atLevel: 1) == [.firstFaultEndsTheScan])
    }

    @Test("Strict dispatch propagates a fault even after distinct alternatives", arguments: 0...3)
    func checksPriority(successes: Int) throws {
        var tried: [Int] = []
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            let _: _NativeSendOutcome<Int> = try _nativeCollectSendOutcome { visit in
                for index in 0...4 {
                    tried.append(index)
                    if index == successes { throw NativeMachineEvaluationError.divisionByZero }
                    visit(index, nil)
                }
            }
        }
        #expect(tried == Array(0...successes))
    }

    @Test("Public send commits one distinct outcome only after successful enumeration")
    func completedSelection() throws {
        let same: _NativeSendOutcome<Int> = try _nativeCollectSendOutcome { visit in visit(1, nil); visit(1, nil) }
        #expect(try same.selected(reason: "missing") == 1)
        let different: _NativeSendOutcome<Int> = try _nativeCollectSendOutcome { visit in visit(1, nil); visit(2, nil) }
        #expect(throws: GeneratedMachineError.ambiguousAction) { try different.selected(reason: "missing") }
        let reply = TransitionEffectObservation(1, named: "reply", fields: [])
        let replies: _NativeSendOutcome<Int> = try _nativeCollectSendOutcome { visit in
            visit(1, reply)
            visit(1, reply)
            visit(1, nil)
        }
        #expect(throws: GeneratedMachineError.ambiguousAction) { try replies.selected(reason: "missing") }
        let missing = GeneratedMachineError.noMatchingSuccessor(reason: "No outcome")
        #expect(throws: missing) { try _singleNativeOutcome([Int](), missing: missing, ambiguous: .ambiguousAction) }
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try _singleNativeOutcome([1, 2], missing: missing, ambiguous: .ambiguousAction)
        }
        #expect(try _singleNativeOutcome([1], missing: missing, ambiguous: .ambiguousAction) == 1)
    }
}

private extension OutcomeDispatch {
    func replacing(observations observationsValue: [Bool]? = nil) -> Self {
        Self(alternatives: alternatives, observations: observationsValue ?? observations, successes: successes,
            outcome: outcome, phase: phase)
    }
}
