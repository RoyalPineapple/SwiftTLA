import SortAlgorithmsExampleModel
import SwiftTLA
import Testing

/// One move of a run: the frame, the machine steps the run had taken after it, and whether the
/// model lets the array hold a value twice in the state the move ended in.
private struct Move {
    let frame: SortFrame
    let machineSteps: Int
    let arrayMayRepeatAValue: Bool
}

/// Steps `run` until a frame is finished, or for `limit` moves.
private func recordedMoves<Run: SortRun>(
    of start: Run, limit: Int, arrayMayRepeatAValue: (Run) -> Bool = { _ in false }
) throws -> (moves: [Move], end: Run) {
    var run = start
    var moves: [Move] = []
    while moves.count < limit, moves.last?.frame.finished != true {
        let frame = try run.step()
        moves.append(Move(frame: frame, machineSteps: run.machineSteps, arrayMayRepeatAValue: arrayMayRepeatAValue(run)))
    }
    return (moves, run)
}

extension SortAlgorithm {
    /// The moves of one run to its end, and the frame and step count of one more `step()` after the end.
    fileprivate func moves(_ input: [Int]) throws -> (moves: [Move], afterEnd: Move) {
        func finish<Run: SortRun>(_ result: (moves: [Move], end: Run)) throws -> (moves: [Move], afterEnd: Move) {
            var end = result.end
            let frame = try end.step()
            return (result.moves, Move(frame: frame, machineSteps: end.machineSteps, arrayMayRepeatAValue: false))
        }
        // No move takes less than one machine step, so the step limit of the model also limits the moves.
        switch self {
        case .bubble:
            let run = try BubbleSortRun(input: input)
            return try finish(try recordedMoves(of: run, limit: run.machine.configuration.stepBound))
        case .insertion:
            let run = try InsertionSortRun(input: input)
            return try finish(try recordedMoves(of: run, limit: run.machine.configuration.stepBound))
        case .selection:
            let run = try SelectionSortRun(input: input)
            return try finish(try recordedMoves(of: run, limit: run.machine.configuration.stepBound))
        case .merge:
            let run = try MergeSortRun(input: input)
            // The rule of the model's invariant `itemsArePermutationOfInputOutsideTheCopyBack`.
            return try finish(try recordedMoves(of: run, limit: run.machine.configuration.stepBound) { run in
                let state = run.machine.state
                return state.copied > state.low && state.copied < state.high
            })
        }
    }

    /// The steps `runToCompletion` reports for a new machine of the model.
    fileprivate func stepsToCompletion(_ input: [Int]) throws -> Int {
        switch self {
        case .bubble:
            var machine = try BubbleSort.Machine.makeMachine(configuration: .init(input: input))
            return try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        case .insertion:
            var machine = try InsertionSort.Machine.makeMachine(configuration: .init(input: input))
            return try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        case .selection:
            var machine = try SelectionSort.Machine.makeMachine(configuration: .init(input: input))
            return try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        case .merge:
            var machine = try MergeSort.Machine.makeMachine(configuration: .init(input: input))
            return try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        }
    }
}

private let fixedInputs: [[Int]] = [
    [], [7], [1, 2], [2, 1], [3, 3, 3], [1, 2, 3, 4, 5], [5, 4, 3, 2, 1], [2, 1, 2, 1, 2],
    [0, -1, 0, -1, 5, -7], [.max, 0, .min, 0, .max], [9, 8, 7, 1, 2, 3, 6, 5, 4]
]

/// Inputs from one seed. Small value ranges repeat values. Counts cover lengths that are and are not powers of two.
private func seededInputs() -> [[Int]] {
    var generator = SeededGenerator(state: 0x50B7_F4A3)
    var inputs = (0..<120).map { _ in
        let maximum = Int.random(in: 0...20, using: &generator)
        let count = Int.random(in: 0...33, using: &generator)
        return (0..<count).map { _ in Int.random(in: -maximum...maximum, using: &generator) }
    }
    // The window's largest input: 96 bars, each value once.
    inputs.append(Array(1...96).shuffled(using: &generator))
    return inputs
}

/// The frames the sort visualizer draws come from the generated machine of each sorting model.
struct SortMoveFrameTests {
    private func expectFramesOfAWholeRun(_ algorithm: SortAlgorithm, _ input: [Int]) throws {
        let (moves, afterEnd) = try algorithm.moves(input)
        let label = Comment(rawValue: "\(algorithm.rawValue) \(input)")
        let positions = Set(input.indices)

        // The run ends, in one finished frame, with the array in the order plain Swift sorts it.
        #expect(moves.last?.frame.finished == true, label)
        #expect(moves.filter(\.frame.finished).count == 1, label)
        #expect(moves.last?.frame.items == input.sorted(), label)
        #expect(moves.last?.frame.settled == positions, label)

        var machineSteps = 0
        for move in moves {
            let frame = move.frame
            #expect(frame.items.count == input.count, label)
            if !move.arrayMayRepeatAValue {
                #expect(frame.items.sorted() == input.sorted(), label)
            }
            #expect(positions.isSuperset(of: frame.compared), label)
            #expect(positions.isSuperset(of: frame.written), label)
            #expect(positions.isSuperset(of: frame.settled), label)
            #expect(frame.runs.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= input.count }, label)
            #expect(frame.output.count <= input.count, label)
            // A move is one machine step, or steps that only select the next step and the step they select.
            #expect((1...3).contains(move.machineSteps - machineSteps), label)
            machineSteps = move.machineSteps
        }

        // The moves took the steps a run to completion of a new machine takes.
        #expect(machineSteps == (try algorithm.stepsToCompletion(input)), label)
        // After the end a move sends nothing.
        #expect(afterEnd.frame == moves.last?.frame, label)
        #expect(afterEnd.machineSteps == machineSteps, label)
    }

    @Test("the moves of a run end with the sorted array and take the steps of a run to completion, on fixed inputs",
          arguments: SortAlgorithm.allCases)
    func framesOfFixedInputs(algorithm: SortAlgorithm) throws {
        for input in fixedInputs { try expectFramesOfAWholeRun(algorithm, input) }
    }

    @Test("the moves of a run end with the sorted array and take the steps of a run to completion, on seeded random inputs",
          arguments: SortAlgorithm.allCases)
    func framesOfSeededRandomInputs(algorithm: SortAlgorithm) throws {
        for input in seededInputs() { try expectFramesOfAWholeRun(algorithm, input) }
    }

    @Test("a run to the end from any move gives the finished frame and the same number of machine steps",
          arguments: SortAlgorithm.allCases)
    func runsToTheEndFromTheMiddle(algorithm: SortAlgorithm) throws {
        for input in fixedInputs {
            let total = try algorithm.stepsToCompletion(input)
            let moveCount = try algorithm.moves(input).moves.count
            for taken in 0...moveCount {
                var run = try algorithm.run(input)
                for _ in 0..<taken { _ = try run.step() }
                let frame = try run.runToEnd()
                #expect(frame == SortFrame(items: input.sorted(), settled: Set(input.indices), note: "Sorted", finished: true))
                #expect(run.machineSteps == total, "\(algorithm.rawValue) \(input) after \(taken) moves")
            }
        }
    }

    @Test("a bubble sort move shows the compared pair, the exchange and the settled end")
    func bubbleSortFrames() throws {
        let (moves, _) = try SortAlgorithm.bubble.moves([2, 1])
        #expect(moves.map(\.frame) == [
            // `compare` selects `swap`: two machine steps.
            SortFrame(items: [1, 2], compared: [0, 1], written: [0, 1], note: "Out of order: swap"),
            // `compare` ends the pass.
            SortFrame(items: [1, 2], settled: [1], note: "The largest value has reached its place"),
            // `compare` selects `finish`: two machine steps.
            SortFrame(items: [1, 2], settled: [0, 1], note: "Sorted", finished: true)
        ])
        #expect(moves.map(\.machineSteps) == [2, 3, 5])
    }

    @Test("an insertion sort move shows the sliding value, its neighbour and the ordered front")
    func insertionSortFrames() throws {
        let (moves, _) = try SortAlgorithm.insertion.moves([2, 3, 1])
        #expect(moves.map(\.frame) == [
            SortFrame(items: [2, 3, 1], compared: [0, 1], settled: [0, 1], note: "The new value is in place"),
            // `compare` selects `slide`: two machine steps.
            SortFrame(items: [2, 1, 3], compared: [1, 2], written: [1, 2], settled: [0, 1], note: "Slide the new value left"),
            SortFrame(items: [1, 2, 3], compared: [0, 1], written: [0, 1], settled: [0, 1], note: "Slide the new value left"),
            // The value is at the front: there is no neighbour to compare.
            SortFrame(items: [1, 2, 3], compared: [0], settled: [0, 1, 2], note: "The new value is in place"),
            SortFrame(items: [1, 2, 3], settled: [0, 1, 2], note: "Sorted", finished: true)
        ])
        #expect(moves.map(\.machineSteps) == [1, 3, 5, 6, 8])
    }

    @Test("a selection sort move shows the compared pair, then the exchange that settles one position")
    func selectionSortFrames() throws {
        let (moves, _) = try SortAlgorithm.selection.moves([3, 1, 2])
        #expect(moves.map(\.frame) == [
            SortFrame(items: [3, 1, 2], compared: [0, 1], note: "Look for the smallest value left"),
            SortFrame(items: [3, 1, 2], compared: [1, 2], note: "Look for the smallest value left"),
            // `scan` selects `place`: two machine steps.
            SortFrame(items: [1, 3, 2], written: [0, 1], settled: [0], note: "Put the smallest value next"),
            SortFrame(items: [1, 3, 2], compared: [1, 2], settled: [0], note: "Look for the smallest value left"),
            SortFrame(items: [1, 2, 3], written: [1, 2], settled: [0, 1], note: "Put the smallest value next"),
            SortFrame(items: [1, 2, 3], settled: [0, 1, 2], note: "Sorted", finished: true)
        ])
        #expect(moves.map(\.machineSteps) == [1, 2, 4, 5, 7, 9])
    }

    @Test("a merge sort move shows the two runs, each value taken into the output row and each value copied back")
    func mergeSortFrames() throws {
        let (moves, _) = try SortAlgorithm.merge.moves([2, 1])
        #expect(moves.map(\.frame) == [
            SortFrame(items: [2, 1], runs: [0..<1, 1..<2], note: "Zip two sorted runs together"),
            // `compare` selects `takeRight`, then `takeLeft`: two machine steps each.
            SortFrame(items: [2, 1], compared: [0, 1], written: [1], output: [1], runs: [0..<1, 1..<2],
                      note: "Take the smaller front value"),
            SortFrame(items: [2, 1], compared: [0], written: [0], output: [1, 2], runs: [0..<1, 1..<2],
                      note: "Take the smaller front value"),
            // `compare` selects `copyBack`, which selects `copyOne`: three machine steps. The array holds 1 twice.
            SortFrame(items: [1, 1], written: [0], output: [1, 2], note: "Copy the merged run back"),
            SortFrame(items: [1, 2], written: [1], output: [1, 2], note: "Copy the merged run back"),
            // `copyBack` selects `startMerge`, which selects `finish`: three machine steps.
            SortFrame(items: [1, 2], settled: [0, 1], note: "Sorted", finished: true)
        ])
        #expect(moves.map(\.machineSteps) == [1, 3, 5, 8, 10, 13])
        // The model lets the array repeat a value only in the state the fourth move ends in.
        #expect(moves.map(\.arrayMayRepeatAValue) == [false, false, false, true, false, false])
    }
}
