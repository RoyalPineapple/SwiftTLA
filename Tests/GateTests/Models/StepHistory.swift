// The first transition changes only the marker. It must not evaluate the division.
// The conditional chooses its branch once at the start, even after the marker changes.
@TLAModel struct StepHistory {
    private(set) var value = 0
    private(set) var ready = false

    @Action mutating func prepare() throws {
        try #when(!ready)
        ready = true
    }

    @Action mutating func advance() throws {
        try #when(ready && value < 2)
        value += 1
    }

    @Temporal var beginsEmpty: TemporalProperty {
        .conditional(!ready, then: .always(value <= 2), else: .always(false))
    }

    @Temporal var increases: TemporalProperty {
        .alwaysStep(on: value) { (before: Int, after: Int) -> Bool in
            2 / (after - before) == 2
        }
    }
}
