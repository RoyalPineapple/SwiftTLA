@TLAModel struct Counter {
    static let limit = 5
    private(set) var count = 0
    private(set) var steps = 0

    @Action mutating func add(@In(1...3) amount: Int) throws {
        try #when(count + amount <= Self.limit)
        count += amount
        if count == Self.limit { steps = 0 } else { steps += 1 }
    }

    @Action @Fair mutating func reset() throws {
        try #when(count == Self.limit)
        count = 0
    }

    @Invariant var bounded: Bool { count <= Self.limit }
}
