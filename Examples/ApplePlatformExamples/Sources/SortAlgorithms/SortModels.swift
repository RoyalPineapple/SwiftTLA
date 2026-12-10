import SwiftTLA
import SwiftTLAMacros

// Four sequential sorting algorithms over an array from the configuration.
//
// DSL sequence indices start at one. Each step that writes the array is a `Do` step with no condition,
// so the generated machine writes the one or two elements in the array's own buffer. A step that
// compares only moves cursors and selects the next step.

/// Bubble sort. Each pass moves the largest unsettled value to position `unsettled`, then `unsettled` moves left.
///
/// `compare` looks at positions `cursor` and `cursor + 1`. `swap` exchanges that pair.
/// Positions after `unsettled` hold their final values.
@TLAModel
public enum BubbleSort {
    public struct Configuration: Sendable {
        public let input: [Int]
    }

    public struct State {
        public var items: [Int]
        public var unsettled: Int
        public var cursor: Int = 1
    }

    public enum Action: String, CaseIterable, Sendable {
        case compare
        case finish
        case swap
        case Terminating
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "BubbleSort") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                items: .value(config.input),
                unsettled: .value(config.input.count))

            Algorithm("BubbleSort", fairness: .weak) {
                While(Action.compare, state.unsettled > 1) {
                    If(state.cursor >= state.unsettled) {
                        // The pass is over: the largest unsettled value is at `unsettled`.
                        state.unsettled.set(state.unsettled - 1)
                        state.cursor.set(1)
                    }.ElseIf(state.items[state.cursor] > state.items[state.cursor + 1]) {
                        Goto(Action.swap)
                    } else: {
                        state.cursor += 1
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.swap) {
                    state.items.swapAt(state.cursor, state.cursor + 1)
                    state.cursor += 1
                    Goto(Action.compare)
                }

                Invariant("cursorsStayInRange") {
                    state.unsettled >= 0 && state.unsettled <= state.items.count
                        && state.cursor >= 1 && (state.cursor <= state.unsettled || state.cursor == 1)
                }
                Invariant("itemsArePermutationOfInput") {
                    state.items.count == config.input.count
                        && IntRange(1, through: config.input.count).allSatisfy { index in
                            state.items.filter { value in value == config.input[index] }.count
                                == config.input.filter { value in value == config.input[index] }.count
                        }
                }
                // Every position after `unsettled` holds a value no smaller than any value before it, in order.
                Invariant("settledSuffixIsSorted") {
                    IntRange(state.unsettled + 1, through: state.items.count - 1).allSatisfy { index in
                        state.items[index] <= state.items[index + 1]
                    }
                }
                Invariant("finishedItemsAreSorted") {
                    !Finished() || IntRange(1, through: state.items.count - 1).allSatisfy { index in
                        state.items[index] <= state.items[index + 1]
                    }
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

/// Insertion sort. The value that starts at position `next` slides left until its left neighbour is no larger.
///
/// `compare` looks at positions `cursor - 1` and `cursor`. `slide` exchanges that pair.
/// Positions before `next` are in order among themselves, apart from the sliding value at `cursor`.
@TLAModel
public enum InsertionSort {
    public struct Configuration: Sendable {
        public let input: [Int]
    }

    public struct State {
        public var items: [Int]
        public var next: Int = 2
        public var cursor: Int = 2
    }

    public enum Action: String, CaseIterable, Sendable {
        case compare
        case finish
        case slide
        case Terminating
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "InsertionSort") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                items: .value(config.input))

            Algorithm("InsertionSort", fairness: .weak) {
                While(Action.compare, state.next <= state.items.count) {
                    If(state.cursor == 1) {
                        // The value reached the front. Take the next value.
                        state.cursor.set(state.next + 1)
                        state.next += 1
                    }.ElseIf(state.items[state.cursor - 1] > state.items[state.cursor]) {
                        Goto(Action.slide)
                    } else: {
                        // The value is in place. Take the next value.
                        state.cursor.set(state.next + 1)
                        state.next += 1
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.slide) {
                    state.items.swapAt(state.cursor - 1, state.cursor)
                    state.cursor.set(state.cursor - 1)
                    Goto(Action.compare)
                }

                Invariant("cursorsStayInRange") {
                    state.next >= 2 && state.cursor >= 1 && state.cursor <= state.next
                        && (state.next <= state.items.count + 1 || state.next == 2)
                }
                Invariant("itemsArePermutationOfInput") {
                    state.items.count == config.input.count
                        && IntRange(1, through: config.input.count).allSatisfy { index in
                            state.items.filter { value in value == config.input[index] }.count
                                == config.input.filter { value in value == config.input[index] }.count
                        }
                }
                // The prefix is in order everywhere except at the pair the sliding value has yet to pass.
                Invariant("prefixIsSortedApartFromTheSlidingValue") {
                    IntRange(1, through: state.next - 1).allSatisfy { index in
                        index + 1 > state.items.count || index + 1 == state.cursor
                            || state.items[index] <= state.items[index + 1]
                    }
                }
                Invariant("finishedItemsAreSorted") {
                    !Finished() || IntRange(1, through: state.items.count - 1).allSatisfy { index in
                        state.items[index] <= state.items[index + 1]
                    }
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

/// Selection sort. Each pass finds the smallest value from `start` to the end and puts it at `start`.
///
/// `scan` compares positions `smallest` and `cursor`. `place` exchanges positions `start` and `smallest`.
/// Positions before `start` hold their final values.
@TLAModel
public enum SelectionSort {
    public struct Configuration: Sendable {
        public let input: [Int]
    }

    public struct State {
        public var items: [Int]
        public var start: Int = 1
        public var cursor: Int = 2
        public var smallest: Int = 1
    }

    public enum Action: String, CaseIterable, Sendable {
        case scan
        case finish
        case place
        case Terminating
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SelectionSort") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                items: .value(config.input))

            Algorithm("SelectionSort", fairness: .weak) {
                While(Action.scan, state.start < state.items.count) {
                    If(state.cursor > state.items.count) {
                        Goto(Action.place)
                    }.ElseIf(state.items[state.cursor] < state.items[state.smallest]) {
                        state.smallest.set(state.cursor)
                        state.cursor += 1
                    } else: {
                        state.cursor += 1
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.place) {
                    state.items.swapAt(state.start, state.smallest)
                    state.smallest.set(state.start + 1)
                    state.cursor.set(state.start + 2)
                    state.start += 1
                    Goto(Action.scan)
                }

                Invariant("cursorsStayInRange") {
                    state.start >= 1 && state.smallest >= state.start && state.smallest < state.cursor
                        && (state.cursor <= state.items.count + 1 || state.cursor == state.start + 1)
                }
                Invariant("itemsArePermutationOfInput") {
                    state.items.count == config.input.count
                        && IntRange(1, through: config.input.count).allSatisfy { index in
                            state.items.filter { value in value == config.input[index] }.count
                                == config.input.filter { value in value == config.input[index] }.count
                        }
                }
                Invariant("settledPrefixIsSorted") {
                    IntRange(1, through: state.start - 2).allSatisfy { index in
                        state.items[index] <= state.items[index + 1]
                    }
                }
                Invariant("finishedItemsAreSorted") {
                    !Finished() || IntRange(1, through: state.items.count - 1).allSatisfy { index in
                        state.items[index] <= state.items[index + 1]
                    }
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

/// Bottom-up merge sort. Each pass merges neighbouring sorted runs of `width` values, then `width` doubles.
///
/// `startMerge` sets the runs `low ..< middle` and `middle ..< high` of `items`, with `left` and `right` at their
/// fronts. `compare` compares positions `left` and `right`. `takeLeft` and `takeRight` append one value to
/// `output`. `copyBack` then selects `copyOne` for each merged value, which writes position `copied` of `items`.
@TLAModel
public enum MergeSort {
    public struct Configuration: Sendable {
        public let input: [Int]
    }

    public struct State {
        public var items: [Int]
        public var output: [Int] = [Int]()
        public var width: Int = 1
        public var low: Int = 1
        public var middle: Int = 1
        public var high: Int = 1
        public var left: Int = 1
        public var right: Int = 1
        public var copied: Int = 1
    }

    public enum Action: String, CaseIterable, Sendable {
        case startMerge
        case finish
        case compare
        case takeLeft
        case takeRight
        case copyBack
        case copyOne
        case Terminating
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MergeSort") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                items: .value(config.input))

            Algorithm("MergeSort", fairness: .weak) {
                While(Action.startMerge, state.width < state.items.count) {
                    // The left run starts at `low`. A run stops at the end of the array.
                    If(state.low + state.width > state.items.count) {
                        state.middle.set(state.items.count + 1)
                        state.right.set(state.items.count + 1)
                        state.high.set(state.items.count + 1)
                    }.ElseIf(state.low + state.width * 2 > state.items.count) {
                        state.middle.set(state.low + state.width)
                        state.right.set(state.low + state.width)
                        state.high.set(state.items.count + 1)
                    } else: {
                        state.middle.set(state.low + state.width)
                        state.right.set(state.low + state.width)
                        state.high.set(state.low + state.width * 2)
                    }
                    Goto(Action.compare)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.compare) {
                    If(state.left == state.middle) {
                        If(state.right == state.high) {
                            Goto(Action.copyBack)
                        } else: {
                            Goto(Action.takeRight)
                        }
                    }.ElseIf(state.right == state.high) {
                        Goto(Action.takeLeft)
                    }.ElseIf(state.items[state.left] <= state.items[state.right]) {
                        Goto(Action.takeLeft)
                    } else: {
                        Goto(Action.takeRight)
                    }
                }
                Do(Action.takeLeft) {
                    state.output.append(state.items[state.left])
                    state.left += 1
                    Goto(Action.compare)
                }
                Do(Action.takeRight) {
                    state.output.append(state.items[state.right])
                    state.right += 1
                    Goto(Action.compare)
                }
                Do(Action.copyBack) {
                    If(state.copied < state.high) {
                        Goto(Action.copyOne)
                    }.ElseIf(state.high > state.items.count) {
                        // The pass is over. The next pass merges runs twice as long, from the front.
                        state.low.set(1)
                        state.left.set(1)
                        state.middle.set(1)
                        state.right.set(1)
                        state.high.set(1)
                        state.copied.set(1)
                        state.width.set(state.width * 2)
                        state.output.set([Int]())
                        Goto(Action.startMerge)
                    } else: {
                        // The next merge starts where this one stopped. Between merges both runs are empty.
                        state.low.set(state.high)
                        state.left.set(state.high)
                        state.middle.set(state.high)
                        state.right.set(state.high)
                        state.output.set([Int]())
                        Goto(Action.startMerge)
                    }
                }
                Do(Action.copyOne) {
                    state.items[state.copied].set(state.output[state.copied - state.low + 1])
                    state.copied += 1
                    Goto(Action.copyBack)
                }

                Invariant("cursorsStayInRange") {
                    state.low >= 1 && state.low <= state.left && state.left <= state.middle
                        && state.middle <= state.right && state.right <= state.high
                        && state.high <= state.items.count + 1
                        && state.copied >= state.low
                        && state.output.count == (state.left - state.low) + (state.right - state.middle)
                }
                // During the copy back, `items` holds some merged values twice. At every other step it is a permutation.
                Invariant("itemsArePermutationOfInputOutsideTheCopyBack") {
                    state.items.count == config.input.count
                        && ((state.copied > state.low && state.copied < state.high)
                            || IntRange(1, through: config.input.count).allSatisfy { index in
                                state.items.filter { value in value == config.input[index] }.count
                                    == config.input.filter { value in value == config.input[index] }.count
                            })
                }
                Invariant("outputIsSorted") {
                    IntRange(1, through: state.output.count - 1).allSatisfy { index in
                        state.output[index] <= state.output[index + 1]
                    }
                }
                Invariant("finishedItemsAreSorted") {
                    !Finished() || IntRange(1, through: state.items.count - 1).allSatisfy { index in
                        state.items[index] <= state.items[index + 1]
                    }
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension BubbleSort.Configuration {
    /// A step limit no run reaches. A pass over `unsettled` values takes at most two steps for each pair and one to end the pass.
    public var stepBound: Int { input.count * (input.count + 1) + 2 }
}

extension InsertionSort.Configuration {
    /// A step limit no run reaches. Each value takes at most two steps for each position it passes and one to stop.
    public var stepBound: Int { input.count * (input.count + 1) + 2 }
}

extension SelectionSort.Configuration {
    /// A step limit no run reaches. A pass takes one step for each position, one to leave the scan and one to place.
    public var stepBound: Int { input.count * (input.count + 3) + 2 }
}

extension MergeSort.Configuration {
    /// A step limit no run reaches. A pass takes at most four steps for each value and three for each merge.
    public var stepBound: Int {
        var passes = 0
        var width = 1
        while width < input.count {
            passes += 1
            width *= 2
        }
        return passes * 7 * input.count + 2
    }
}

// The properties each model states, in words, for the window. The tests check them on every array of up to four
// values taken from three values.

extension BubbleSort {
    public static let statedProperties = "Checked on small inputs: stays a rearrangement of the input · "
        + "the settled end stays sorted · sorted at the end · finishes"
}

extension InsertionSort {
    public static let statedProperties = "Checked on small inputs: stays a rearrangement of the input · "
        + "the front stays sorted apart from the sliding value · sorted at the end · finishes"
}

extension SelectionSort {
    public static let statedProperties = "Checked on small inputs: stays a rearrangement of the input · "
        + "the settled front stays sorted · sorted at the end · finishes"
}

extension MergeSort {
    public static let statedProperties = "Checked on small inputs: is a rearrangement of the input except while a merged run "
        + "is copied back · the merged row stays sorted · sorted at the end · finishes"
}

/// One checked run of each sorting model for one input. A run selects every property of its model and
/// keeps the deadlock check, so a reachable state with no step before the end fails the run.
public enum ArraySortingChecks {
    public static func bubble(_ name: String, input: [Int]) -> BubbleSort.Machine.ValidationScenario {
        .run(name, configuration: .init(input: input),
             checking: [.cursorsStayInRange, .itemsArePermutationOfInput, .settledSuffixIsSorted,
                        .finishedItemsAreSorted, .terminates])
    }

    public static func insertion(_ name: String, input: [Int]) -> InsertionSort.Machine.ValidationScenario {
        .run(name, configuration: .init(input: input),
             checking: [.cursorsStayInRange, .itemsArePermutationOfInput, .prefixIsSortedApartFromTheSlidingValue,
                        .finishedItemsAreSorted, .terminates])
    }

    public static func selection(_ name: String, input: [Int]) -> SelectionSort.Machine.ValidationScenario {
        .run(name, configuration: .init(input: input),
             checking: [.cursorsStayInRange, .itemsArePermutationOfInput, .settledPrefixIsSorted,
                        .finishedItemsAreSorted, .terminates])
    }

    public static func merge(_ name: String, input: [Int]) -> MergeSort.Machine.ValidationScenario {
        .run(name, configuration: .init(input: input),
             checking: [.cursorsStayInRange, .itemsArePermutationOfInputOutsideTheCopyBack, .outputIsSorted,
                        .finishedItemsAreSorted, .terminates])
    }
}
