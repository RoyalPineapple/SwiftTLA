import SwiftTLA

public enum SortedMergeChecks {
    public typealias Run = SortedMerge.Machine.ValidationScenario

    /// One checked run for one pair of inputs. It selects every property and keeps the deadlock
    /// check, so a reachable state with no step before the end fails the run.
    public static func run(_ name: String, left: [Int], right: [Int]) -> Run {
        .run(name, configuration: .init(left: left, right: right),
             checking: [.cursorsStayInRange, .mergedIsStrictlyIncreasing, .mergedHoldsOnlyInputValues,
                        .finishedMergeHoldsEveryInputValue, .terminates])
    }

    public static let bothEmpty = run("bothEmpty", left: [], right: [])
    public static let leftOnly = run("leftOnly", left: [0, 0, 1], right: [])
    public static let rightOnly = run("rightOnly", left: [], right: [2, 2])
    public static let interleaved = run("interleaved", left: [1, 4, 6], right: [2, 3, 7])
    public static let sharedAndRepeatedValues = run("sharedAndRepeatedValues", left: [1, 3, 3, 5], right: [2, 3, 5, 5])

    public static let scenarios = [bothEmpty, leftOnly, rightOnly, interleaved, sharedAndRepeatedValues]
}
