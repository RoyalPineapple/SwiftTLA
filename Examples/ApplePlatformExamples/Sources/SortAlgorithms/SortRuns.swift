import SwiftTLA

// Each run maps the state of a generated machine to a frame. The models count positions from one;
// a frame counts them from zero.

/// Bubble sort, one move for each compared pair.
///
/// `compare` only selects the next step. When it selects `swap`, the move takes both steps, so the
/// window shows the comparison and the exchange together. When it selects `finish`, the move takes
/// both and the run is over.
public struct BubbleSortRun: SortRun {
    public private(set) var machine: BubbleSort.Machine
    public private(set) var machineSteps = 0

    public init(input: [Int]) throws {
        machine = try .makeMachine(configuration: .init(input: input))
    }

    public mutating func step() throws -> SortFrame {
        let before = machine.state
        let pair = [before.cursor - 1, before.cursor]
        switch try location(machine.enabledActions()) {
        case .compare:
            try take(.compare)
            switch try location(machine.enabledActions()) {
            case .swap:
                try take(.swap)
                return frame(compared: pair, written: pair, note: "Out of order: swap")
            case .finish:
                try take(.finish)
                return .sorted(machine.state.items)
            case .compare, .Terminating:
                return machine.state.unsettled < before.unsettled
                    ? frame(note: "The largest value has reached its place")
                    : frame(compared: pair, note: "In order: move on")
            }
        case .swap:
            try take(.swap)
            return frame(written: pair, note: "Out of order: swap")
        case .finish:
            try take(.finish)
            return .sorted(machine.state.items)
        case .Terminating:
            return .sorted(machine.state.items)
        }
    }

    public mutating func runToEnd() throws -> SortFrame {
        machineSteps += try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        return .sorted(machine.state.items)
    }

    private mutating func take(_ action: BubbleSort.Action) throws {
        try machine.send(action)
        machineSteps += 1
    }

    /// Positions after `unsettled` hold their final values.
    private func frame(compared: [Int] = [], written: [Int] = [], note: String) -> SortFrame {
        let state = machine.state
        return SortFrame(items: state.items, compared: compared, written: written,
                         settled: Set(state.unsettled..<state.items.count), note: note)
    }
}

/// Insertion sort, one move for each compared pair.
///
/// `compare` only selects the next step. When it selects `slide`, the move takes both steps. When it
/// selects `finish`, the move takes both and the run is over.
public struct InsertionSortRun: SortRun {
    public private(set) var machine: InsertionSort.Machine
    public private(set) var machineSteps = 0

    public init(input: [Int]) throws {
        machine = try .makeMachine(configuration: .init(input: input))
    }

    public mutating func step() throws -> SortFrame {
        let before = machine.state
        // The sliding value and its left neighbour. At the front there is no neighbour.
        let pair = before.cursor > 1 ? [before.cursor - 2, before.cursor - 1] : [before.cursor - 1]
        switch try location(machine.enabledActions()) {
        case .compare:
            try take(.compare)
            switch try location(machine.enabledActions()) {
            case .slide:
                try take(.slide)
                return frame(compared: pair, written: pair, note: "Slide the new value left")
            case .finish:
                try take(.finish)
                return .sorted(machine.state.items)
            case .compare, .Terminating:
                return frame(compared: pair, note: "The new value is in place")
            }
        case .slide:
            try take(.slide)
            return frame(written: pair, note: "Slide the new value left")
        case .finish:
            try take(.finish)
            return .sorted(machine.state.items)
        case .Terminating:
            return .sorted(machine.state.items)
        }
    }

    public mutating func runToEnd() throws -> SortFrame {
        machineSteps += try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        return .sorted(machine.state.items)
    }

    private mutating func take(_ action: InsertionSort.Action) throws {
        try machine.send(action)
        machineSteps += 1
    }

    /// Positions before `next` are in order among themselves, apart from the sliding value.
    private func frame(compared: [Int] = [], written: [Int] = [], note: String) -> SortFrame {
        let state = machine.state
        return SortFrame(items: state.items, compared: compared, written: written,
                         settled: Set(0..<(state.next - 1)), note: note)
    }
}

/// Selection sort, one move for each comparison and one for each placed value.
///
/// `scan` compares one pair, or it only selects the next step when the pass is over. When it selects
/// `place`, the move takes both steps. When it selects `finish`, the move takes both and the run is over.
public struct SelectionSortRun: SortRun {
    public private(set) var machine: SelectionSort.Machine
    public private(set) var machineSteps = 0

    public init(input: [Int]) throws {
        machine = try .makeMachine(configuration: .init(input: input))
    }

    public mutating func step() throws -> SortFrame {
        let before = machine.state
        let placed = [before.start - 1, before.smallest - 1]
        switch try location(machine.enabledActions()) {
        case .scan:
            try take(.scan)
            switch try location(machine.enabledActions()) {
            case .place:
                try take(.place)
                return frame(written: placed, note: "Put the smallest value next")
            case .finish:
                try take(.finish)
                return .sorted(machine.state.items)
            case .scan, .Terminating:
                return frame(compared: [before.smallest - 1, before.cursor - 1], note: "Look for the smallest value left")
            }
        case .place:
            try take(.place)
            return frame(written: placed, note: "Put the smallest value next")
        case .finish:
            try take(.finish)
            return .sorted(machine.state.items)
        case .Terminating:
            return .sorted(machine.state.items)
        }
    }

    public mutating func runToEnd() throws -> SortFrame {
        machineSteps += try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        return .sorted(machine.state.items)
    }

    private mutating func take(_ action: SelectionSort.Action) throws {
        try machine.send(action)
        machineSteps += 1
    }

    /// Positions before `start` hold their final values.
    private func frame(compared: [Int] = [], written: [Int] = [], note: String) -> SortFrame {
        let state = machine.state
        return SortFrame(items: state.items, compared: compared, written: written,
                         settled: Set(0..<(state.start - 1)), note: note)
    }
}

/// Bottom-up merge sort, one move for each new pair of runs, each value taken and each value copied back.
///
/// `compare` and `copyBack` only select the next step, so a move takes them together with the step
/// that follows: `takeLeft` or `takeRight` appends one value to the output row, `copyOne` writes one
/// value of the output row to the array, and `startMerge` sets the next two runs. When `startMerge`
/// selects `finish`, the move takes that step too and the run is over.
///
/// While a merged run is copied back, the array holds some merged values twice: the frames in which
/// the machine's `copied` is after `low` and before `high`.
public struct MergeSortRun: SortRun {
    public private(set) var machine: MergeSort.Machine
    public private(set) var machineSteps = 0

    public init(input: [Int]) throws {
        machine = try .makeMachine(configuration: .init(input: input))
    }

    public mutating func step() throws -> SortFrame {
        while true {
            let before = machine.state
            switch try location(machine.enabledActions()) {
            case .compare:
                try take(.compare)
            case .copyBack:
                try take(.copyBack)
            case .startMerge:
                try take(.startMerge)
                // The loop of the model is over when this step selects `finish`.
                if try location(machine.enabledActions()) == .compare {
                    return frame(runs: true, note: "Zip two sorted runs together")
                }
            case .takeLeft:
                try take(.takeLeft)
                return frame(compared: fronts(before), written: [before.left - 1], runs: true,
                             note: "Take the smaller front value")
            case .takeRight:
                try take(.takeRight)
                return frame(compared: fronts(before), written: [before.right - 1], runs: true,
                             note: "Take the smaller front value")
            case .copyOne:
                try take(.copyOne)
                return frame(written: [before.copied - 1], runs: false, note: "Copy the merged run back")
            case .finish:
                try take(.finish)
                return .sorted(machine.state.items)
            case .Terminating:
                return .sorted(machine.state.items)
            }
        }
    }

    public mutating func runToEnd() throws -> SortFrame {
        machineSteps += try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
        return .sorted(machine.state.items)
    }

    private mutating func take(_ action: MergeSort.Action) throws {
        try machine.send(action)
        machineSteps += 1
    }

    /// The front of each run that still has a value: the positions `compare` looks at.
    private func fronts(_ state: MergeSort.State) -> [Int] {
        (state.left < state.middle ? [state.left - 1] : []) + (state.right < state.high ? [state.right - 1] : [])
    }

    /// The runs are `low ..< middle` and `middle ..< high`.
    private func frame(compared: [Int] = [], written: [Int] = [], runs: Bool, note: String) -> SortFrame {
        let state = machine.state
        return SortFrame(items: state.items, compared: compared, written: written, output: state.output,
                         runs: runs ? [(state.low - 1)..<(state.middle - 1), (state.middle - 1)..<(state.high - 1)] : [],
                         note: note)
    }
}
