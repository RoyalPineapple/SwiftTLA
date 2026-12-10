/// What the window draws after one move. Positions are zero-based indices of `items`.
///
/// A run computes every field from the generated machine: its state before and after the steps of
/// the move, and the actions it took.
public struct SortFrame: Equatable, Sendable {
    public var items: [Int]
    /// Positions compared in this move.
    public var compared: [Int] = []
    /// Positions written in this move.
    public var written: [Int] = []
    /// Positions the algorithm has finished with.
    public var settled: Set<Int> = []
    /// The second row of a merge: the values taken so far, in order. Empty for the in-place sorts.
    public var output: [Int] = []
    /// The two runs a merge is zipping together, as ranges of `items`.
    public var runs: [Range<Int>] = []
    public var note = ""
    public var finished = false

    public init(
        items: [Int], compared: [Int] = [], written: [Int] = [], settled: Set<Int> = [], output: [Int] = [],
        runs: [Range<Int>] = [], note: String = "", finished: Bool = false
    ) {
        self.items = items
        self.compared = compared
        self.written = written
        self.settled = settled
        self.output = output
        self.runs = runs
        self.note = note
        self.finished = finished
    }

    /// The frame of a run that reached its end.
    static func sorted(_ items: [Int]) -> SortFrame {
        SortFrame(items: items, settled: Set(items.indices), note: "Sorted", finished: true)
    }
}
