import SortAlgorithmsExampleModel
import SortedMergeExampleModel
import SwiftTLA

/// One checked run of each sorting model for one input. A run selects every property of its model and keeps the
/// deadlock check, so a reachable state with no step before the end fails the run.
enum ArraySortingChecks {
    static func bubble(_ name: String, input: [Int]) -> CheckRequest<BubbleSort.Machine> {
        .init(name, configuration: .init(input: input), checking: Set(BubbleSort.Machine.Property.allCases))
    }

    static func insertion(_ name: String, input: [Int]) -> CheckRequest<InsertionSort.Machine> {
        .init(name, configuration: .init(input: input), checking: Set(InsertionSort.Machine.Property.allCases))
    }

    static func selection(_ name: String, input: [Int]) -> CheckRequest<SelectionSort.Machine> {
        .init(name, configuration: .init(input: input), checking: Set(SelectionSort.Machine.Property.allCases))
    }

    static func merge(_ name: String, input: [Int]) -> CheckRequest<MergeSort.Machine> {
        .init(name, configuration: .init(input: input), checking: Set(MergeSort.Machine.Property.allCases))
    }
}

/// One checked run of the sorted-merge example for one pair of inputs, with every property and the deadlock check.
enum SortedMergeChecks {
    static func run(_ name: String, left: [Int], right: [Int]) -> CheckRequest<SortedMerge.Machine> {
        .init(name, configuration: .init(left: left, right: right), checking: Set(SortedMerge.Machine.Property.allCases))
    }

    static let scenarios = [
        run("bothEmpty", left: [], right: []), run("leftOnly", left: [0, 0, 1], right: []),
        run("rightOnly", left: [], right: [2, 2]), run("interleaved", left: [1, 4, 6], right: [2, 3, 7]),
        run("sharedAndRepeatedValues", left: [1, 3, 3, 5], right: [2, 3, 5, 5])
    ]
}
