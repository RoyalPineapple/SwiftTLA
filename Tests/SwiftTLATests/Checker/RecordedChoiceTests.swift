import Testing
@testable import SwiftTLA

struct RecordedChoiceTests {
    @Test("The successful callback identifies the exact physical arm even with duplicate labels and snapshots")
    func typedSuccessor() throws {
        let start = try DuplicateUnionSuccessorModel.Machine.makeMachine()
        var checking = CheckingContext(registers: try start.initialCheckingRegisters())
        var observations: [RecordedChoice] = []
        #expect(recordedChoice() == nil)
        _ = try start.visitSuccessors(for: .pick, checking: &checking) { _ in
            observations.append(try #require(recordedChoice()))
            return true
        }
        // The third and fifth outcomes repeat earlier snapshots under the very same action.
        #expect(observations.map(\.taken) == [[0], [1], [3]])
        #expect(observations.allSatisfy { $0.sizes == [5] })
        for arm in [0, 2] {
            var selected: [RecordedChoice] = []
            let choice = RecordedChoice(taken: [arm], sizes: [5], values: [.int(arm + 1)])
            let found = try withRecordedChoice(choice) {
                try start.visitSuccessors(for: .pick, checking: &checking) { _ in
                    selected.append(try #require(recordedChoice()))
                    return true
                }
            }
            #expect(found)
            #expect(selected == [choice])
        }
        #expect(recordedChoice() == nil)
    }

    @Test("The selected run reaches neither earlier refused alternatives nor later siblings")
    func oneAttempt() throws {
        var attempts: [[Int]] = []
        var visits: [RecordedChoice] = []
        func visit() throws {
            try _forEachAuthoredSuccessor(of: 0, { value in
                let first = try _oneOf(0...2)
                let second = try _oneOf(0...first)
                attempts.append([first, second])
                try _when(first != 1, "refused")
                value = first + second
            }, { _ in visits.append(try #require(recordedChoice())) })
        }
        let chosen = RecordedChoice(taken: [2, 1], sizes: [3, 3], values: [.int(2), .int(1)])
        try withRecordedChoice(chosen, visit)
        #expect(attempts == [[2, 1]])
        #expect(visits == [chosen])
        attempts.removeAll()
        visits.removeAll()
        #expect(throws: RecordedChoiceError.mismatch) {
            try withRecordedChoice(.init(taken: [1, 0], sizes: [3, 2], values: [.int(1), .int(0)]), visit)
        }
        #expect(attempts == [[1, 0]])
        #expect(visits.isEmpty)
        attempts.removeAll()
        try visit()
        #expect(attempts == [[0, 0], [1, 0], [1, 1], [2, 0], [2, 1], [2, 2]])
        #expect(visits.map(\.taken) == [[0, 0], [2, 0], [2, 1], [2, 2]])
        #expect(visits.first?.sizes == [3, 1])
    }

    @Test("An equal-width permutation is rejected before the wrong arm can run")
    func staleOrder() throws {
        var tapes: [RecordedChoice] = []
        try _forEachAuthoredSuccessor(of: 0, { $0 = try _oneOf([7, 9]) }, { _ in
            tapes.append(try #require(recordedChoice()))
        })
        let first = try #require(tapes.first)
        #expect(first.values == [.int(7)])
        var consumed: [Int] = []
        #expect(throws: RecordedChoiceError.mismatch) {
            try withRecordedChoice(first) {
                try _forEachAuthoredSuccessor(of: 0, { value in
                    value = try _oneOf([9, 7])
                    consumed.append(value)
                }, { _ in Issue.record("A different arm was delivered") })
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
                try withRecordedChoice(tape) {
                    try _forEachAuthoredSuccessor(of: 0, { $0 = try _oneOf([7, 9]) }, { _ in visits += 1 })
                }
            }
            #expect(visits == 0)
        }
        let empty = RecordedChoice(taken: [], sizes: [])
        #expect(throws: RecordedChoiceError.mismatch) { try withRecordedChoice(empty) {} }
        var observed: RecordedChoice?
        try withRecordedChoice(empty) {
            try _forEachAuthoredSuccessor(of: 0, { $0 = 1 }, { _ in observed = recordedChoice() })
        }
        #expect(observed == empty)
        var calls = 0
        #expect(throws: RecordedChoiceError.mismatch) {
            try withRecordedChoice(empty) {
                for _ in 0..<2 {
                    try _forEachAuthoredSuccessor(of: 0, { _ in calls += 1 }, { _ in })
                }
            }
        }
        #expect(calls == 1)
    }
}
