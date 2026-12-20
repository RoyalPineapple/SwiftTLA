import MergeAlgorithm
import SwiftTLA
import XCTest

final class SortedMergeCorrectnessTests: XCTestCase {
    private func start(_ left: [Int], _ right: [Int]) throws -> SortedMerge.Machine {
        try SortedMerge.Machine.makeMachine(configuration: .init(left: left, right: right))
    }

    /// Runs the generated merge to its end and compares it with plain Swift.
    private func assertMergeEqualsPlainSwift(_ left: [Int], _ right: [Int], line: UInt = #line) throws {
        var machine = try start(left, right)
        XCTAssertTrue(try machine.assumptionsHold(), line: line)
        let steps = try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        let expected = Set(left).union(right).sorted()
        XCTAssertEqual(machine.state.merged, expected, "left \(left) right \(right)", line: line)
        XCTAssertEqual(machine.state.leftTaken, left.count, line: line)
        XCTAssertEqual(machine.state.rightTaken, right.count, line: line)
        // One pick for each input element, one append for each distinct value, the pick that leaves
        // the loop, and finish.
        XCTAssertEqual(steps, left.count + right.count + expected.count + 2, line: line) // UNCONFIRMED
        XCTAssertEqual(try machine.enabledActions(), [.Terminating], line: line)
    }

    func testGeneratedMergeEqualsPlainSwiftOnFixedInputs() throws {
        try assertMergeEqualsPlainSwift([], [])
        try assertMergeEqualsPlainSwift([1], [])
        try assertMergeEqualsPlainSwift([], [1])
        try assertMergeEqualsPlainSwift([1, 2, 3], [4, 5, 6])
        try assertMergeEqualsPlainSwift([4, 5, 6], [1, 2, 3])
        try assertMergeEqualsPlainSwift([1, 3, 3, 5, 8], [2, 3, 8, 9])
        try assertMergeEqualsPlainSwift([0, 0, 0], [0, 0])
        try assertMergeEqualsPlainSwift([-5, -1, 7], [-5, -2, 7, 7, 9])
        try assertMergeEqualsPlainSwift([.min, 0, .max], [.min, .max])
    }

    func testGeneratedMergeEqualsPlainSwiftOnSeededRandomInputs() throws {
        var generator = SeededGenerator(state: 0x5EED_2026)
        func sortedList(count: Int, through maximum: Int) -> [Int] {
            (0..<count).map { _ in Int.random(in: 0...maximum, using: &generator) }.sorted()
        }
        // Small value ranges repeat values inside one list and across the two lists.
        for _ in 0..<300 {
            let maximum = Int.random(in: 0...40, using: &generator)
            let left = sortedList(count: Int.random(in: 0...30, using: &generator), through: maximum)
            let right = sortedList(count: Int.random(in: 0...30, using: &generator), through: maximum)
            try assertMergeEqualsPlainSwift(left, right)
        }
        // One input far larger than any checked input.
        try assertMergeEqualsPlainSwift(sortedList(count: 5_000, through: 8_000), sortedList(count: 4_000, through: 8_000))
    }

    func testSendingOneStepAtATimeReachesTheStateOfTheRun() throws {
        let left = [1, 3], right = [3]
        var run = try start(left, right)
        let steps = try run.runToCompletion(maximumSteps: run.configuration.stepBound)

        var stepped = try start(left, right)
        var sent: [SortedMerge.Action] = []
        while sent.count <= stepped.configuration.stepBound {
            let enabled = try stepped.enabledActions()
            XCTAssertEqual(enabled.count, 1)
            guard let action = enabled.first, action != .Terminating else { break }
            try stepped.step(action)
            sent.append(action)
        }
        // 1 is picked and appended, the left 3 is picked and appended, the right 3 is picked and
        // dropped, the next pick leaves the loop.
        XCTAssertEqual(sent, [.pick, .append, .pick, .append, .pick, .pick, .finish]) // UNCONFIRMED
        XCTAssertEqual(sent.count, steps)
        XCTAssertEqual(stepped.snapshot, run.snapshot)
        XCTAssertEqual(stepped.state.merged, [1, 3])
        XCTAssertEqual(stepped.state.candidate, 3)
    }

    func testStepLimitStopsTheRunAndKeepsItsCompletedSteps() throws {
        var machine = try start([1, 2], [])
        // pick 1, append 1, pick 2: the limit is reached before 2 is appended.
        XCTAssertThrowsError(try machine.runToCompletion(maximumSteps: 3)) { error in
            XCTAssertEqual(error as? RunToCompletionError, .stepLimitExceeded(limit: 3, location: "append")) // UNCONFIRMED
        }
        XCTAssertEqual(machine.state.merged, [1])
        XCTAssertEqual(machine.state.candidate, 2)
        XCTAssertEqual(machine.state.leftTaken, 2)

        // The run continues from the kept state: append 2, the pick that leaves the loop, finish.
        XCTAssertEqual(try machine.runToCompletion(maximumSteps: 3), 3) // UNCONFIRMED
        XCTAssertEqual(machine.state.merged, [1, 2])
    }

    func testCancelledTaskTakesNoStep() async throws {
        let initial = try start([1, 2, 3], [2, 4])
        let after = await Task { () -> SortedMerge.Machine.Snapshot? in
            withUnsafeCurrentTask { $0?.cancel() }
            var machine = initial
            do {
                try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
                return nil
            } catch is CancellationError {
                return machine.snapshot
            } catch {
                return nil
            }
        }.value
        XCTAssertEqual(after, initial.snapshot)
    }

    func testUnsortedInputBreaksTheModelAssumption() throws {
        XCTAssertTrue(try start([1, 1, 2], [0]).assumptionsHold())
        XCTAssertFalse(try start([2, 1], []).assumptionsHold())
        XCTAssertFalse(try start([], [0, 3, 2]).assumptionsHold())
    }

    func testMergeThatDropsTheRestOfTheLongerInputStopsShortOfTheEnd() throws {
        typealias Machine = TailDroppingMerge.Machine
        // 1 is merged, the left input is used up, and the defective loop stops before 2. The check of this defect is
        // in `SortedMergeChecks`; this replays the steps it finds.
        let configuration = TailDroppingMerge.Configuration(left: [1], right: [2])
        var machine = try Machine.makeMachine(configuration: configuration)
        for action: Machine.Action in [.pick, .append, .pick, .finish] { try machine.step(action) }
        XCTAssertEqual(machine.state.merged, [1])
        XCTAssertEqual(machine.state.leftTaken, 1)
        XCTAssertEqual(machine.state.rightTaken, 0)
        XCTAssertEqual(try machine.enabledActions(), [.Terminating])
    }
}
