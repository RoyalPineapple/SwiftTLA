// Two distinct empty ranges, then the three keys in the last window.
@TLAModel struct RangeOrder {
    private(set) var window: Range<Int> = 1..<1

    @Action mutating func advance() throws {
        try #when(window.isEmpty)
        if window == 1..<1 {
            window = 2..<2
        } else {
            window = 2..<5
        }
    }

    private var repeated: [Int] { window.flatMap { key in [key, key] } }
    private var grid: Set<Int> { Set(window.flatMap { row in (1...2).map { column in row * 10 + column } }) }

    @Invariant var inOrder: Bool {
        window.isEmpty
            ? repeated.isEmpty && grid.isEmpty
            : repeated == [2, 2, 3, 3, 4, 4] && grid == Set([21, 22, 31, 32, 41, 42])
    }
}
