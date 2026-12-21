// The target asks for fairness. This counter makes no progress promise.
@TLAModel struct SafetyCounter {
    let limit: Int
    private(set) var count = 0

    @Action mutating func tick() throws {
        try #when(count < limit + 1)
        count += 1
    }

    @Refinement(behavior: .initialAndNext)
    var asTally: Tally { Tally(limit: limit + 1, count: count) }
}
