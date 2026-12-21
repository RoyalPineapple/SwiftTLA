@TLALibrary enum Counts {
    static func next(_ value: Int) -> Int { plusOne(value) }
    private static func plusOne(_ value: Int) -> Int { value + 1 }
}

@TLALibrary enum Limits {
    static func canCount(_ value: Int, through limit: Int) -> Bool { Counts.next(value) <= limit }
}

// The shared functions stop the counter at three.
@TLAModel struct SharedCounter {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try #when(Limits.canCount(count, through: 3))
        count = Counts.next(count)
    }

    @Invariant var staysInRange: Bool { count <= 3 }
}
