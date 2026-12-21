// After skipping idle and zero, keep both twos before the three.
@TLAModel struct Readings {
    @TLATag("kind") enum Entry: Hashable { case reading(value: Int), idle }
    private(set) var entries: [Entry] = []
    private(set) var weights = TotalMap(keys: [1, 2], repeating: 2)

    var values: [Int] {
        entries.compactMap { entry -> Int? in
            if case let .reading(value) = entry, value > 0 { return value }
            return nil
        }
    }

    @Action mutating func record() throws {
        try #when(entries.isEmpty)
        entries = [.reading(value: 2), .idle, .reading(value: 0), .reading(value: 2), .reading(value: 3)]
    }

    @Invariant var extracted: Bool {
        entries.isEmpty || (values == [2, 2, 3] && values.foldRight(0) { $0 + $1 } == sum(weights, over: [1, 2]) + 3)
    }

    @Invariant var product: Bool {
        values.foldRight(1) { $0 * $1 } == (entries.isEmpty ? 1 : 12)
    }
}
