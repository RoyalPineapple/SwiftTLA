// PROTOTYPE: these steppers are plain Swift, written by hand, so that the window can be designed now.
// They are NOT generated from SwiftTLA models and nothing here is checked. Each one is written as a
// state machine that takes one step at a time, the shape a generated machine has, so that a generated
// machine can replace it without changing the window.

/// What the window draws after one step.
struct SortFrame {
    var items: [Int]
    /// Positions being compared in this step.
    var compared: [Int] = []
    /// Positions written in this step.
    var written: [Int] = []
    /// Positions known to be in their final place.
    var settled: Set<Int> = []
    /// The second row of a merge: the values taken so far, in order. Empty for the in-place sorts.
    var output: [Int] = []
    /// The two runs a merge is zipping together, as ranges of `items`.
    var runs: [Range<Int>] = []
    var note = ""
    var finished = false
}

enum SortAlgorithm: String, CaseIterable, Identifiable {
    case bubble = "Bubble sort"
    case insertion = "Insertion sort"
    case selection = "Selection sort"
    case merge = "Merge sort"

    var id: String { rawValue }

    func stepper(_ items: [Int]) -> any SortStepper {
        switch self {
        case .bubble: BubbleSort(items: items)
        case .insertion: InsertionSort(items: items)
        case .selection: SelectionSort(items: items)
        case .merge: MergeSort(items: items)
        }
    }
}

protocol SortStepper {
    /// Takes one step and returns what to draw.
    mutating func step() -> SortFrame
}

struct BubbleSort: SortStepper {
    var items: [Int]
    var end: Int
    var cursor = 0

    init(items: [Int]) { self.items = items; end = items.count }

    mutating func step() -> SortFrame {
        let settled = Set(end..<items.count)
        guard end > 1 else {
            return SortFrame(items: items, settled: Set(items.indices), note: "Sorted", finished: true)
        }
        guard cursor + 1 < end else {
            end -= 1
            cursor = 0
            return SortFrame(items: items, settled: Set(end..<items.count), note: "The largest value has reached its place")
        }
        let pair = [cursor, cursor + 1]
        var frame = SortFrame(items: items, compared: pair, settled: settled)
        if items[cursor] > items[cursor + 1] {
            items.swapAt(cursor, cursor + 1)
            frame.items = items
            frame.written = pair
            frame.note = "Out of order: swap"
        } else {
            frame.note = "In order: move on"
        }
        cursor += 1
        return frame
    }
}

struct InsertionSort: SortStepper {
    var items: [Int]
    var next = 1
    var cursor = 1

    init(items: [Int]) { self.items = items }

    mutating func step() -> SortFrame {
        guard next < items.count else {
            return SortFrame(items: items, settled: Set(items.indices), note: "Sorted", finished: true)
        }
        let settled = Set(0..<next)
        if cursor > 0, items[cursor - 1] > items[cursor] {
            let pair = [cursor - 1, cursor]
            items.swapAt(cursor - 1, cursor)
            cursor -= 1
            return SortFrame(items: items, compared: pair, written: pair, settled: settled, note: "Slide the new value left")
        }
        let placed = cursor
        next += 1
        cursor = next
        return SortFrame(items: items, compared: placed > 0 ? [placed - 1, placed] : [placed],
                         settled: Set(0..<next), note: "The new value is in place")
    }
}

struct SelectionSort: SortStepper {
    var items: [Int]
    var start = 0
    var cursor = 1
    var smallest = 0

    init(items: [Int]) { self.items = items }

    mutating func step() -> SortFrame {
        guard start + 1 < items.count else {
            return SortFrame(items: items, settled: Set(items.indices), note: "Sorted", finished: true)
        }
        let settled = Set(0..<start)
        if cursor < items.count {
            let pair = [smallest, cursor]
            if items[cursor] < items[smallest] { smallest = cursor }
            cursor += 1
            return SortFrame(items: items, compared: pair, settled: settled, note: "Look for the smallest value left")
        }
        let pair = [start, smallest]
        items.swapAt(start, smallest)
        start += 1
        smallest = start
        cursor = start + 1
        return SortFrame(items: items, written: pair, settled: Set(0..<start), note: "Put the smallest value next")
    }
}

/// Bottom-up merge sort. Each merge zips two neighbouring sorted runs into the output row, then copies it back.
struct MergeSort: SortStepper {
    var items: [Int]
    var width = 1
    var low = 0
    var left = 0
    var right = 0
    var output: [Int] = []
    var merging = false

    init(items: [Int]) { self.items = items }

    mutating func step() -> SortFrame {
        guard width < items.count else {
            return SortFrame(items: items, settled: Set(items.indices), note: "Sorted", finished: true)
        }
        let middle = min(low + width, items.count)
        let high = min(low + 2 * width, items.count)
        let runs = [low..<middle, middle..<high]
        if !merging {
            merging = true
            left = low
            right = middle
            output = []
            return SortFrame(items: items, runs: runs, note: "Zip two sorted runs together")
        }
        if left < middle || right < high {
            let takeLeft = right >= high || (left < middle && items[left] <= items[right])
            let compared = [left < middle ? left : nil, right < high ? right : nil].compactMap { $0 }
            let taken = takeLeft ? left : right
            output.append(items[taken])
            if takeLeft { left += 1 } else { right += 1 }
            return SortFrame(items: items, compared: compared, written: [taken], output: output, runs: runs,
                             note: "Take the smaller front value")
        }
        items.replaceSubrange(low..<high, with: output)
        let written = Array(low..<high)
        merging = false
        low = high
        if low >= items.count {
            low = 0
            width *= 2
        }
        let frame = SortFrame(items: items, written: written, output: output, runs: [], note: "Copy the merged run back")
        output = []
        return frame
    }
}
