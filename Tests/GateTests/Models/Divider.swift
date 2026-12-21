@TLAModel struct Divider {
    private(set) var count = 7
    private(set) var last = 0

    @Action mutating func divide(@In(-2...2) by: Int) throws {
        try #when(by != 0 && count / by > -10)
        last = count % by
        count = count / by
    }

    // Swift rounds a quotient toward zero.
    @Invariant var truncates: Bool { -7 / 2 == -3 && -7 % 2 == -1 && 7 / -2 == -3 && 7 % -2 == 1 }
}

// The same step without its guard: dividing by zero is reachable, and the check must say so.
@TLAModel struct DividerUnguarded {
    private(set) var count = 7
    private(set) var last = 0

    @Action mutating func divide(@In(-2...2) by: Int) throws {
        last = count % by
        count = count / by
    }
}
