import Testing
@testable import SwiftTLA

/// Replay asks one action for one complete successor snapshot.
struct SuccessorMatchingTests {
    @Test("A match includes hidden control, not only the visible fields")
    func matchesHiddenControl() throws {
        let start = try HiddenRouteChoice.Machine.makeMachine()
        let targets = try start.successors(for: .fork)
        try #require(targets.count == 2)
        #expect(targets.allSatisfy { $0.state.value == 0 })
        #expect(targets[0].snapshot != targets[1].snapshot)

        var results: Set<Int> = []
        for target in targets {
            var matched = try #require(try start.successor(for: .fork, matching: target.snapshot))
            #expect(matched.snapshot == target.snapshot)
            let goesLeft = try target.isEnabled(.left)
            #expect(try matched.isEnabled(.left) == goesLeft)
            try matched.send(goesLeft ? .left : .right)
            #expect(matched.state.value == (goesLeft ? 1 : 2))
            results.insert(matched.state.value)
        }
        #expect(results == [1, 2])
        #expect(try start.successor(for: .fork, matching: start.snapshot) == nil)
    }

    @Test("A match stops before a later arm is evaluated")
    func stopsAtMatch() throws {
        let start = try RegisterInLaterArm.Machine.makeMachine()
        var context = CheckingContext(registers: try start.initialCheckingRegisters())
        let checked = try start.successors(for: .pick, checking: &context)
        #expect(checked.map(\.state.result) == [6, 7])
        let first = try #require(checked.first)

        #expect(throws: NativeMachineEvaluationError.checkingContextRequired) { try start.successors(for: .pick) }
        #expect(try start.successor(for: .pick, matching: first.snapshot)?.state.result == 6)
        #expect(throws: NativeMachineEvaluationError.checkingContextRequired) {
            try start.successor(for: .pick, matching: start.snapshot)
        }
    }

    @Test("A matching sibling wins over a failed one, and a missing match reports the failure",
          arguments: [true, false])
    func prefersMatchToSiblingFailure(matchComesFirst: Bool) throws {
        // The test attribute cannot name a case that the model macro generates.
        let action: DivisionBesideMatch.Action = matchComesFirst ? .matchFirst : .failFirst
        let start = try DivisionBesideMatch.Machine.makeMachine()
        var reached: [DivisionBesideMatch.Machine] = []
        var context = CheckingContext(registers: try start.initialCheckingRegisters())
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try start.visitSuccessors(for: action, checking: &context) { successor in
                reached.append(successor)
                return true
            }
        }
        let target = try #require(reached.first)
        #expect(reached.count == 1 && target.state.result == 6)
        #expect(try start.successor(for: action, matching: target.snapshot)?.state.result == 6)
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try start.successor(for: action, matching: start.snapshot)
        }
    }
}
