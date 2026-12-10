import SwiftTLA

/// One sort of one input, drawn one move at a time.
///
/// A run owns the machine generated from one of the sorting models and changes the array only by
/// sending that machine an action. It holds no array of its own.
public protocol SortRun: Sendable {
    /// The number of steps the machine has taken.
    var machineSteps: Int { get }

    /// Takes the machine steps of one visible move with `send` and returns what to draw.
    ///
    /// A move is one machine step, or a step that only selects the next step together with the step
    /// it selects. At the end of the run it sends nothing and returns the finished frame again.
    mutating func step() throws -> SortFrame

    /// Runs the machine to its end with `runToCompletion` and returns the finished frame.
    mutating func runToEnd() throws -> SortFrame
}

/// A run found its machine at a place where no step is possible.
public struct SortRunStopped: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
}

/// The control location of a sequential machine: the one action that can run next.
func location<Action>(_ enabled: [Action]) throws -> Action {
    guard let action = enabled.first else { throw SortRunStopped(description: "No step is possible here.") }
    return action
}

public enum SortAlgorithm: String, CaseIterable, Identifiable, Sendable {
    case bubble = "Bubble sort"
    case insertion = "Insertion sort"
    case selection = "Selection sort"
    case merge = "Merge sort"

    public var id: String { rawValue }

    /// Builds the generated machine of this algorithm's model for `input`.
    public func run(_ input: [Int]) throws -> any SortRun {
        switch self {
        case .bubble: try BubbleSortRun(input: input)
        case .insertion: try InsertionSortRun(input: input)
        case .selection: try SelectionSortRun(input: input)
        case .merge: try MergeSortRun(input: input)
        }
    }

    /// The properties this algorithm's model states, in words.
    public var statedProperties: String {
        switch self {
        case .bubble: BubbleSort.statedProperties
        case .insertion: InsertionSort.statedProperties
        case .selection: SelectionSort.statedProperties
        case .merge: MergeSort.statedProperties
        }
    }
}
