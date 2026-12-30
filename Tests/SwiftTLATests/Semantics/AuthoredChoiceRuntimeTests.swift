import Testing
@testable import SwiftTLA

/// The runtime under the model words: one run of a step per combination of `#oneOf` choices.
@Suite("Authored choice runtime")
struct AuthoredChoiceRuntimeTests {
    @Test("typed dispatch preserves a plain throwing action's refusal and normal reply")
    func typedRefusal() throws {
        func legacy(_ enabled: Bool) throws -> Bool {
            try _when(enabled, "stock is empty")
            return false
        }
        let dispatch: (() throws -> Bool) throws(SwiftTLA.Refusal) -> Bool = SwiftTLA._refusing
        #expect(throws: SwiftTLA.Refusal(reason: "stock is empty")) { try dispatch { try legacy(false) } }
        let reply = try dispatch { try legacy(true) }
        #expect(reply == false)
    }

    @Test("a step runs once for each combination of choices, and a refused run leaves no state")
    func everyCombinationRunsOnce() throws {
        var reached: [[Int]] = []
        try _forEachAuthoredSuccessor(of: [Int](), { picked, choices, _ in
            let member = try _oneOf(Set([1, 2, 3]), choices: choices)
            let offset = try _oneOf([10, 20], choices: choices)
            try _when(member != 2, "member is 2")
            picked = [member, offset]
        }, { picked, _ in reached.append(picked) })
        #expect(reached.count == 4)
        #expect(Set(reached) == [[1, 10], [1, 20], [3, 10], [3, 20]])
    }

    @Test("a choice among no values refuses the step")
    func emptyChoiceRefuses() throws {
        var count = 0
        try _forEachAuthoredSuccessor(of: 0, { value, choices, _ in
            value = try _oneOf(Set<Int>(), choices: choices)
        }, { _, _ in count += 1 })
        #expect(count == 0)
    }

    @Test("A failure in the visitor or an execution limit escapes the choice loop immediately")
    func preservesVisitorThrows() throws {
        for reason in [NativeMachineEvaluationError.divisionByZero, .recursionDepthExceeded(1)] {
            var attempts: [Int] = []
            var callbacks = 0
            #expect(throws: reason) {
                try _forEachAuthoredSuccessor(of: 0, { value, choices, _ in
                    value = try _oneOf([1, 2], choices: choices)
                    attempts.append(value)
                    if !reason.isModelEvaluationFailure { throw reason }
                }, { _, _ in
                    callbacks += 1
                    throw reason
                })
            }
            #expect(attempts == [1])
            #expect(callbacks == (reason.isModelEvaluationFailure ? 1 : 0))
        }
    }

    @Test("An output-bearing run commits exactly the successful prefix before a fault",
          arguments: [1, 2])
    func stopsWithOutputs(failingChoice: Int) throws {
        var attempts: [Int] = []
        var published: [Int] = []
        var outputs: [Int] = []
        #expect(throws: NativeMachineEvaluationError.emptySequence) {
            try _forEachAuthoredSuccessor(of: 0, { value, choices, _ in
                value += try _oneOf([1, 2, 3], choices: choices)
                attempts.append(value)
                if value == failingChoice { throw NativeMachineEvaluationError.emptySequence }
            }, said: { value in
                [TransitionEffectObservation(value, named: "reply", fields: [])]
            }, effects: { value, batch, _ in
                published.append(value)
                outputs.append(contentsOf: try batch.map { try $0.value(as: Int.self) })
            })
        }
        #expect(attempts == Array(1...failingChoice))
        #expect(published == Array(1..<failingChoice))
        #expect(outputs == published)
    }

    @Test("The first false site outranks a later throw and the next choice starts clean")
    func firstAssertionPerChoice() throws {
        let known = AuthoredBranchLocation(file: "Attempt.swift", line: 1, column: 1, endLine: 1, endColumn: 5)
        var attempts: [Int] = []
        var delivered: [Int] = []
        let failure = NativeMachineEvaluationError.assertionFailed(place: "Attempt.swift:2:1", message: "other")
        #expect(throws: failure) {
            try _forEachAuthoredSuccessor(of: 0, sites: [known], { value, choices, assertions in
                func selected() {
                    _authoredAssertionFailed("selected", owner: EnabledChoiceLeaf.self, file: "Attempt.swift",
                                             line: 1, column: 1, assertions: assertions)
                }
                func other() {
                    _authoredAssertionFailed("other", owner: EnabledChoiceLeaf.self, file: "Attempt.swift",
                                             line: 2, column: 1, assertions: assertions)
                }
                value = try _oneOf([1, 2, 3, 4], choices: choices)
                attempts.append(value)
                if value == 1 {
                    selected()
                    other()
                    throw NativeMachineEvaluationError.divisionByZero
                }
                if value == 3 {
                    other()
                    selected()
                    throw NativeMachineEvaluationError.divisionByZero
                }
            }, { value, _ in delivered.append(value) })
        }
        #expect(attempts == [1, 2, 3])
        #expect(delivered == [2])
    }

    @Test("A nested assertion survives a subsequent refusal without committing the step")
    func nestedAssertionPrecedesRefusal() throws {
        var attempts: [Int] = []
        var publications = 0
        func nested(_ value: inout Int, assertions: _AuthoredAssertions?) throws {
            value += 1
            _authoredAssertionFailed("inner", file: "Nested.swift", line: 9, column: 2, assertions: assertions)
            throw Refusal(reason: "late")
        }
        let failure = NativeMachineEvaluationError.assertionFailed(place: "Nested.swift:9:2", message: "inner")
        #expect(throws: failure) {
            try _forEachAuthoredSuccessor(of: 0, { value, choices, assertions in
                value = try _oneOf([1, 2], choices: choices)
                attempts.append(value)
                try nested(&value, assertions: assertions)
            }, said: { value in
                [TransitionEffectObservation(value, named: "reply", fields: [])]
            }, effects: { _, _, _ in publications += 1 })
        }
        #expect(attempts == [1])
        #expect(publications == 0)
    }
}
