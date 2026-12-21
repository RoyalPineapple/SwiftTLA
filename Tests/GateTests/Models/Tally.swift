// Refinement: a detailed model that does what a simpler one says, through a mapping.
@TLAModel struct Tally {
    let limit: Int
    private(set) var count = 0

    @Action @Fair mutating func increment() throws {
        try #when(count < limit)
        count += 1
    }
}

// Two digits in base three count what `Tally` counts.
@TLAModel struct Digits {
    private(set) var threes = 0
    private(set) var ones = 0

    @Action @Fair mutating func tick() throws {
        try #when(threes * 3 + ones < 8)
        if ones == 2 {
            ones = 0
            threes += 1
        } else {
            ones += 1
        }
    }

    @Refinement var asTally: Tally { Tally(limit: 8, count: threes * 3 + ones) }
}

// The wrong mapping: when the ones roll over, the count jumps by two, which `Tally` never does.
@TLAModel struct DigitsSkipping {
    private(set) var threes = 0
    private(set) var ones = 0

    @Action @Fair mutating func tick() throws {
        try #when(threes * 3 + ones < 8)
        if ones == 2 {
            ones = 0
            threes += 1
        } else {
            ones += 1
        }
    }

    @Refinement var asTally: Tally { Tally(limit: 12, count: threes * 4 + ones) }
}

// Nothing makes `tick` happen, so the count may stop short of the limit that `Tally` promises.
@TLAModel struct DigitsUnfair {
    private(set) var threes = 0
    private(set) var ones = 0

    @Action mutating func tick() throws {
        try #when(threes * 3 + ones < 8)
        if ones == 2 {
            ones = 0
            threes += 1
        } else {
            ones += 1
        }
    }

    @Refinement var asTally: Tally { Tally(limit: 8, count: threes * 3 + ones) }
}
