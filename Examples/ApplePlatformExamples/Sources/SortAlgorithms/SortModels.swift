import SwiftTLA
import SwiftTLAMacros

// The cursors stay one-based so the generated State is unchanged for the visualizer.
// A step converts a cursor to a Swift array index only at the actual subscript or swap.

/// Bubble sort. Each pass moves the largest unsettled value to position `unsettled`.
@Fair
@TLAModel
public struct BubbleSort {
    public let input: [Int]

    private(set) public var items: [Int]
    private(set) public var unsettled: Int
    private(set) public var cursor: Int = 1

    init(input: [Int]) {
        self.input = input
        items = input
        unsettled = input.count
    }

    @Process("BubbleSort")
    private static func sort() async throws {
        while try await compare() {
            try await swap()
        }
        try await finish()
    }

    private mutating func compare() -> Progress<Bool> {
        if unsettled <= 1 {
            return .completed(false)
        } else if cursor >= unsettled {
            unsettled -= 1
            cursor = 1
            return .pending
        } else if items[cursor - 1] > items[cursor] {
            return .completed(true)
        } else {
            cursor += 1
            return .pending
        }
    }

    private func finish() {}

    private mutating func swap() {
        items.swapAt(cursor - 1, cursor)
        cursor += 1
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        unsettled >= 0 && unsettled <= items.count && cursor >= 1 && (cursor <= unsettled || cursor == 1)
    }

    @Invariant("itemsArePermutationOfInput") var itemsArePermutationOfInput: Bool {
        items.count == input.count && input.allSatisfy { original in
            items.filter { value in value == original }.count == input.filter { value in value == original }.count
        }
    }

    @Invariant("settledSuffixIsSorted") var settledSuffixIsSorted: Bool {
        (0..<items.count).allSatisfy { index in
            index < unsettled || index + 1 == items.count || items[index] <= items[index + 1]
        }
    }

    @Invariant("finishedItemsAreSorted") var finishedItemsAreSorted: Bool {
        position != .finished || (0..<items.count).allSatisfy { index in index + 1 == items.count || items[index] <= items[index + 1] }
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(position == .finished) }
}

/// Insertion sort. The value at `next` slides left until it reaches its position.
@Fair
@TLAModel
public struct InsertionSort {
    public let input: [Int]

    private(set) public var items: [Int]
    private(set) public var next: Int = 2
    private(set) public var cursor: Int = 2

    init(input: [Int]) {
        self.input = input
        items = input
    }

    @Process("InsertionSort")
    private static func sort() async throws {
        while try await compare() {
            try await slide()
        }
        try await finish()
    }

    private mutating func compare() -> Progress<Bool> {
        if next > items.count {
            return .completed(false)
        } else if cursor != 1 && items[cursor - 2] > items[cursor - 1] {
            return .completed(true)
        } else {
            cursor = next + 1
            next += 1
            return .pending
        }
    }

    private func finish() {}

    private mutating func slide() {
        items.swapAt(cursor - 2, cursor - 1)
        cursor -= 1
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        next >= 2 && cursor >= 1 && cursor <= next && (next <= items.count + 1 || next == 2)
    }

    @Invariant("itemsArePermutationOfInput") var itemsArePermutationOfInput: Bool {
        items.count == input.count && input.allSatisfy { original in
            items.filter { value in value == original }.count == input.filter { value in value == original }.count
        }
    }

    @Invariant("prefixIsSortedApartFromTheSlidingValue") var prefixIsSortedApartFromTheSlidingValue: Bool {
        (0..<(next - 1)).allSatisfy { index in
            index + 1 >= items.count || index + 2 == cursor || items[index] <= items[index + 1]
        }
    }

    @Invariant("finishedItemsAreSorted") var finishedItemsAreSorted: Bool {
        position != .finished || (0..<items.count).allSatisfy { index in index + 1 == items.count || items[index] <= items[index + 1] }
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(position == .finished) }
}

/// Selection sort. Each pass finds the smallest value from `start` and places it there.
@Fair
@TLAModel
public struct SelectionSort {
    public let input: [Int]

    private(set) public var items: [Int]
    private(set) public var start: Int = 1
    private(set) public var cursor: Int = 2
    private(set) public var smallest: Int = 1

    init(input: [Int]) {
        self.input = input
        items = input
    }

    @Process("SelectionSort")
    private static func sort() async throws {
        while try await scan() {
            try await place()
        }
        try await finish()
    }

    private mutating func scan() -> Progress<Bool> {
        if start >= items.count {
            return .completed(false)
        } else if cursor > items.count {
            return .completed(true)
        } else {
            if items[cursor - 1] < items[smallest - 1] {
                smallest = cursor
            }
            cursor += 1
            return .pending
        }
    }

    private func finish() {}

    private mutating func place() {
        items.swapAt(start - 1, smallest - 1)
        smallest = start + 1
        cursor = start + 2
        start += 1
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        start >= 1 && smallest >= start && smallest < cursor
            && (cursor <= items.count + 1 || cursor == start + 1)
    }

    @Invariant("itemsArePermutationOfInput") var itemsArePermutationOfInput: Bool {
        items.count == input.count && input.allSatisfy { original in
            items.filter { value in value == original }.count == input.filter { value in value == original }.count
        }
    }

    @Invariant("settledPrefixIsSorted") var settledPrefixIsSorted: Bool {
        (0..<items.count).allSatisfy { index in index + 2 >= start || items[index] <= items[index + 1] }
    }

    @Invariant("finishedItemsAreSorted") var finishedItemsAreSorted: Bool {
        position != .finished || (0..<items.count).allSatisfy { index in index + 1 == items.count || items[index] <= items[index + 1] }
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(position == .finished) }
}

/// Bottom-up merge sort. Merge two neighbouring runs, copy the output back, then double the run width after each pass.
@Fair
@TLAModel
public struct MergeSort {
    public let input: [Int]

    private(set) public var items: [Int]
    private(set) public var output: [Int] = [Int]()
    private(set) public var width: Int = 1
    private(set) public var low: Int = 1
    private(set) public var middle: Int = 1
    private(set) public var high: Int = 1
    private(set) public var left: Int = 1
    private(set) public var right: Int = 1
    private(set) public var copied: Int = 1

    init(input: [Int]) {
        self.input = input
        items = input
    }

    @Process("MergeSort")
    private static func sort() async throws {
        while try await startMerge() {
            while let takeLeftNext = try await compare() {
                if takeLeftNext {
                    try await takeLeft()
                } else {
                    try await takeRight()
                }
            }
            while try await copyBack() {
                try await copyOne()
            }
        }
        try await finish()
    }

    private mutating func startMerge() -> Bool {
        if width >= items.count {
            return false
        } else if low + width > items.count {
            middle = items.count + 1
            right = items.count + 1
            high = items.count + 1
            return true
        } else if low + width * 2 > items.count {
            middle = low + width
            right = low + width
            high = items.count + 1
            return true
        } else {
            middle = low + width
            right = low + width
            high = low + width * 2
            return true
        }
    }

    private func finish() {}

    private func compare() -> Bool? {
        if left == middle && right == high {
            return nil
        } else if left == middle {
            return false
        } else if right == high {
            return true
        } else {
            return items[left - 1] <= items[right - 1]
        }
    }

    private mutating func takeLeft() {
        output.append(items[left - 1])
        left += 1
    }

    private mutating func takeRight() {
        output.append(items[right - 1])
        right += 1
    }

    private mutating func copyBack() -> Bool {
        if copied < high {
            return true
        } else if high > items.count {
            low = 1
            left = 1
            middle = 1
            right = 1
            high = 1
            copied = 1
            width = width * 2
            output = [Int]()
            return false
        } else {
            low = high
            left = high
            middle = high
            right = high
            output = [Int]()
            return false
        }
    }

    private mutating func copyOne() {
        items[copied - 1] = output[copied - low]
        copied += 1
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        low >= 1 && low <= left && left <= middle && middle <= right && right <= high
            && high <= items.count + 1 && copied >= low && output.count == (left - low) + (right - middle)
    }

    @Invariant("itemsArePermutationOfInputOutsideTheCopyBack") var itemsArePermutationOfInputOutsideTheCopyBack: Bool {
        items.count == input.count && ((copied > low && copied < high) || input.allSatisfy { original in
            items.filter { value in value == original }.count == input.filter { value in value == original }.count
        })
    }

    @Invariant("outputIsSorted") var outputIsSorted: Bool {
        (0..<output.count).allSatisfy { index in index + 1 == output.count || output[index] <= output[index + 1] }
    }

    @Invariant("finishedItemsAreSorted") var finishedItemsAreSorted: Bool {
        position != .finished || (0..<items.count).allSatisfy { index in index + 1 == items.count || items[index] <= items[index + 1] }
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(position == .finished) }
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
