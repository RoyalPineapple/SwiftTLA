import Testing
@testable import SwiftTLA

/// The runtime under the model words: one run of a step per combination of `#oneOf` choices.
@Suite("Authored choice runtime")
struct AuthoredChoiceRuntimeTests {
    @Test("a step runs once for each combination of choices, and a refused run leaves no state")
    func everyCombinationRunsOnce() throws {
        var reached: [[Int]] = []
        try _forEachAuthoredSuccessor(of: [Int](), { picked in
            let member = try _oneOf(Set([1, 2, 3]))
            let offset = try _oneOf([10, 20])
            try _when(member != 2, "member is 2")
            picked = [member, offset]
        }, { reached.append($0) })
        #expect(reached.count == 4)
        #expect(Set(reached) == [[1, 10], [1, 20], [3, 10], [3, 20]])
    }

    @Test("a choice among no values refuses the step")
    func emptyChoiceRefuses() throws {
        var count = 0
        try _forEachAuthoredSuccessor(of: 0, { value in value = try _oneOf(Set<Int>()) }, { _ in count += 1 })
        #expect(count == 0)
    }

    @Test("A failure in the visitor or an execution limit escapes the choice loop immediately")
    func preservesVisitorThrows() throws {
        var callbacks = 0
        for reason in [NativeMachineEvaluationError.divisionByZero, .checkingContextRequired] {
            #expect(throws: reason) {
                try _forEachAuthoredSuccessor(of: 0, onEvaluationFailure: { _ in callbacks += 1 }, { value in
                    value = try _oneOf([1, 2])
                    if !reason.isModelEvaluationFailure { throw reason }
                }, { _ in throw reason })
            }
        }
        #expect(callbacks == 0)
    }

    @Test("An output-bearing run can report a failed choice and continue with a clean copy")
    func continuesWithOutputs() throws {
        var outcomes: [Result<Int, NativeMachineEvaluationError>] = []
        try _forEachAuthoredSuccessor(of: 0, onEvaluationFailure: { outcomes.append(.failure($0)) }, { value in
            value += try _oneOf([1, 2, 3])
            if value == 2 { throw NativeMachineEvaluationError.emptySequence }
        }, said: { _ in [] }, effects: { value, _ in outcomes.append(.success(value)) })
        #expect(outcomes == [.success(1), .failure(.emptySequence), .success(3)])
    }
}
