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
