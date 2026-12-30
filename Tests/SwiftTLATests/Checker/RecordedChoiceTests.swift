import Testing
@testable import SwiftTLA

struct RecordedChoiceTests {
    @Test("The successful callback identifies the exact physical arm even with duplicate labels and snapshots")
    func typedSuccessor() throws {
        let start = try DuplicateUnionSuccessorModel(configuredWith: .init())
        var steps: [MachineStep<DuplicateUnionSuccessorModel>] = []
        try start.visitOutcomes(for: .pick) { outcome in
            if case .step(let step) = outcome { steps.append(step) }
            return true
        }
        let observations = try steps.map { step in try #require(step.recordedReceipt()?.choice) }
        // The third and fifth outcomes repeat earlier snapshots, with independent scripts.
        #expect(observations.map(\.taken) == [[0], [1], [2], [3], [4]])
        #expect(observations.allSatisfy { $0.sizes == [5] })
        for arm in 0..<5 {
            var selected: [RecordedChoice] = []
            let choice = RecordedChoice(taken: [arm], sizes: [5], values: [.int(arm + 1)])
            try start.replayOccurrence(.pick, choice: choice) { step in
                selected.append(try #require(step.recordedBinding().choice))
                return true
            }
            #expect(selected == [choice])
        }
    }

    @Test("The selected run reaches neither earlier refused alternatives nor later siblings")
    func oneAttempt() throws {
        var attempts: [[Int]] = []
        var visits: [RecordedChoice] = []
        func visit(_ cursor: _AuthoredCursor?) throws {
            try _forEachAuthoredSuccessor(of: 0, resuming: cursor, { value, choices, _ in
                let first = try _oneOf(0...2, choices: choices)
                let second = try _oneOf(0...first, choices: choices)
                attempts.append([first, second])
                try _when(first != 1, "refused")
                value = first + second
            }, { _, choices in visits.append(try #require(choices.recorded())) })
        }
        let chosen = RecordedChoice(taken: [2, 1], sizes: [3, 3], values: [.int(2), .int(1)])
        try withRecordedChoice(chosen) { try visit($0) }
        #expect(attempts == [[2, 1]])
        #expect(visits == [chosen])
        attempts.removeAll()
        visits.removeAll()
        #expect(throws: RecordedChoiceError.mismatch) {
            try withRecordedChoice(.init(taken: [1, 0], sizes: [3, 2], values: [.int(1), .int(0)])) { try visit($0) }
        }
        #expect(attempts == [[1, 0]])
        #expect(visits.isEmpty)
        attempts.removeAll()
        try visit(nil)
        #expect(attempts == [[0, 0], [1, 0], [1, 1], [2, 0], [2, 1], [2, 2]])
        #expect(visits.map(\.taken) == [[0, 0], [2, 0], [2, 1], [2, 2]])
        #expect(visits.first?.sizes == [3, 1])
    }

    @Test("An equal-width permutation is rejected before the wrong arm can run")
    func staleOrder() throws {
        var tapes: [RecordedChoice] = []
        try _forEachAuthoredSuccessor(of: 0, { value, choices, _ in
            value = try _oneOf([7, 9], choices: choices)
        }, { _, choices in
            tapes.append(try #require(choices.recorded()))
        })
        let first = try #require(tapes.first)
        #expect(first.values == [.int(7)])
        var consumed: [Int] = []
        #expect(throws: RecordedChoiceError.mismatch) {
            try withRecordedChoice(first) { cursor in
                try _forEachAuthoredSuccessor(of: 0, resuming: cursor, { value, choices, _ in
                    value = try _oneOf([9, 7], choices: choices)
                    consumed.append(value)
                }, { _, _ in Issue.record("A different arm was delivered") })
            }
        }
        #expect(consumed.isEmpty)
    }

    @Test("Missing, malformed, incomplete or stale scripts never publish a candidate")
    func invalidScript() throws {
        let malformed = [
            RecordedChoice(taken: [-1], sizes: [2]), .init(taken: [2], sizes: [2]),
            .init(taken: [0], sizes: [0]), .init(taken: [1], sizes: []), .init(taken: [], sizes: [2]),
            .init(taken: [1], sizes: [3]), .init(taken: [], sizes: []),
            .init(taken: [1, 0], sizes: [2, 1])
        ]
        for tape in malformed {
            var visits = 0
            #expect(throws: RecordedChoiceError.mismatch) {
                try withRecordedChoice(tape) { cursor in
                    try _forEachAuthoredSuccessor(of: 0, resuming: cursor, { value, choices, _ in
                        value = try _oneOf([7, 9], choices: choices)
                    }, { _, _ in visits += 1 })
                }
            }
            #expect(visits == 0)
        }
        let empty = RecordedChoice(taken: [], sizes: [])
        #expect(throws: RecordedChoiceError.mismatch) { try withRecordedChoice(empty) { _ in } }
        var observed: RecordedChoice?
        try withRecordedChoice(empty) { cursor in
            try _forEachAuthoredSuccessor(of: 0, resuming: cursor, { value, _, _ in value = 1 }, { _, choices in
                observed = choices.recorded()
            })
        }
        #expect(observed == empty)
        var calls = 0
        #expect(throws: RecordedChoiceError.mismatch) {
            try withRecordedChoice(empty) { cursor in
                for _ in 0..<2 {
                    try _forEachAuthoredSuccessor(of: 0, resuming: cursor, { _, _, _ in calls += 1 }, { _, _ in })
                }
            }
        }
        #expect(calls == 1)
    }
}
