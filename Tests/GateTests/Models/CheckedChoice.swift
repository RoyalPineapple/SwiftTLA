// The guard at the end cannot erase a failed assertion on the path that chose 2.
@TLAModel struct CheckedChoice {
    private(set) var value = 0

    @Action mutating func choose() throws {
        let n = try #oneOf(0...2)
        assert(n < 2)
        try #when(n == 1)
        value = n
    }
}
