// Initial pair, reversed pair, then its first element incremented.
@TLAModel struct ArrayWrites {
    private(set) var pair = [1, 2]

    @Action mutating func reverse() throws {
        try #when(pair == [1, 2])
        pair.swapAt(0, 1)
    }

    @Action mutating func increment() throws {
        try #when(pair == [2, 1])
        pair[0] += 1
    }

    @Invariant var unchangedOrReversed: Bool { pair == [1, 2] || pair == [2, 1] || pair == [3, 1] }
}

@TLAModel struct ArrayWritePastEnd {
    private(set) var row = [0]
    @Action mutating func write() { row[1] = 9 }
}
