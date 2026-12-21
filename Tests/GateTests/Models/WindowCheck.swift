// Initial state, then one batch. The temporal domain depends on a computed range.
@TLAModel struct WindowCheck {
    private(set) var row = [Int]()
    private(set) var seen: [Int: Int] = [:]
    let limit: Int
    var columns: ClosedRange<Int> { 1...limit }

    @Action mutating func fill() throws {
        try #when(row.isEmpty)
        let batch = (1...2).map { index in
            let increment = index - 1
            return increment + 1
        }
        row.append(contentsOf: batch)
        seen.updateValue(2, forKey: 1)
    }

    @Invariant var consistent: Bool {
        let expected = row.isEmpty ? [] : [1, 2]
        return row == expected && Set<Int>.all(subsetsOf: row).allSatisfy { part in
            let size = part.count
            return size <= row.count
        }
    }

    @Temporal func valid(@In(\Self.columns) column: Int) -> TemporalProperty {
        .always(column >= 1 && row.count <= 2)
    }
}
