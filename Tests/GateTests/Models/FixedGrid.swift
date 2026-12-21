// In each row neither, either, or both columns can be marked. If both are marked,
// their order distinguishes two states. The two rows are independent, giving 5 x 5.
@TLAModel struct FixedGrid {
    enum Row: CaseIterable { case top, bottom }

    private(set) var marks: TotalMap<Row, TotalMap<Int, Int>> = TotalMap { _ in TotalMap(keys: 1...2, repeating: 0) }
    private(set) var count: TotalMap<Row, Int> = TotalMap(repeating: 0)

    @Action mutating func mark(row: Row, @In(1...2) column: Int) throws {
        try #when(marks[row][column] == 0)
        count[row] += 1
        marks[row][column] = count[row]
    }

    @Action mutating func clear(row: Row) {
        marks[row] = marks[row].mapValues { _ in 0 }
        count[row] = 0
    }

    @Invariant var fixed: Bool {
        count.keys == Set(Row.allCases) && marks.values.allSatisfy { $0.count == 2 }
    }
}

@TLAModel struct MissingRead {
    private(set) var scores = TotalMap(keys: 1...2) { $0 * 10 }
    private(set) var result = 0
    @Action mutating func read() { result = scores[3] }
}

@TLAModel struct MissingWrite {
    private(set) var scores = TotalMap([1: 10, 2: 20])
    @Action mutating func write() { scores[3] = 30 }
}
