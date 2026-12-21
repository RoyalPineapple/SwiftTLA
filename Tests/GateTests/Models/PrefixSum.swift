// Start with two entries. Append one entry twice, reading the new list on each turn.
@TLAModel struct PrefixSum {
    private(set) var entries = [2, 3]
    private(set) var sum = 5

    private func sum(_ count: Int) -> Int {
        count == 0 ? 0 : entries[count - 1] + sum(count - 1)
    }

    private static func sum(_ first: Bool) -> Int { first ? 1 : 2 }

    @Action mutating func add() throws {
        try #when(entries.count < 4)
        entries.append(Self.sum(entries.count == 2))
        sum = self.sum(entries.count)
    }

    @Invariant var correct: Bool {
        sum == self.sum(entries.count) && (entries.count == 2 ? sum == 5 : (entries.count == 3 ? sum == 6 : sum == 8))
    }
}
