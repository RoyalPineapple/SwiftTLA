// One starting state and three pairs. No choice out of an empty set.
@TLAModel struct PickPair {
    private(set) var pair: [Int] = []
    @Action mutating func take() throws {
        try #when(pair.isEmpty)
        let first = try #oneOf(0...2)
        let second = try #oneOf(0..<first)
        pair = [first, second]
    }
}

// One bad choice is enough for the definedness check to fail.
@TLAModel struct BadChoice {
    private(set) var value = 0
    @Action mutating func divide() throws {
        let divisor = try #oneOf([0, 1])
        value = 1 / divisor
    }
}

// Before preparation, the first test fails and the empty choice is never evaluated.
// After preparation, a choice is required. An empty collection blocks the step.
@TLAModel struct ReachedChoice {
    private(set) var ready = false
    private(set) var choices: [Bool] = []
    private(set) var count = 0

    @Action mutating func prepare(@In([false, true]) populated: Bool) throws {
        try #when(!ready && count == 0)
        ready = true
        if populated { choices = [false, true] }
    }

    @Action mutating func step() throws {
        try #when(count == 0)
        if ready, try #oneOf(choices) {
            count = 1
        } else {
            count = 2
        }
    }

    @Invariant var blockedWhenEmpty: Bool { !ready || !choices.isEmpty || count == 0 }
}
