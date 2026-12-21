// Initial state, then either hand. A group promises that one of them runs.
@Fair @TLAModel struct GroupFairness {
    private(set) var chosen = 0

    @Action mutating func left() throws {
        try #when(chosen == 0)
        chosen = 1
    }
    @Action mutating func right() throws {
        try #when(chosen == 0)
        chosen = 2
    }

    @Fairness var hands: FairnessRule<Action> { .weak(anyOf: [.left, .right]) }
    @Temporal var chosenEventually: TemporalProperty { .eventually(chosen != 0) }
}
