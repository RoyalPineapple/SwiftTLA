// Initial wait, two decisions with their own next step, two returns to the wait, then nil.
@TLAModel struct Decisions {
    private(set) var marks = Array(repeating: 0, count: 2)
    private(set) var index = 0

    @Process private static func run() async throws {
        while let selected = try await sample() {
            if selected {
                try await select()
            } else {
                try await skip()
            }
        }
    }

    @Step private func sample() -> Bool? {
        guard index < marks.count else { return nil }
        return index == 1
    }
    @Step private mutating func select() { marks[index] = 2; index += 1 }
    @Step private mutating func skip() { marks[index] = 1; index += 1 }

    @Temporal var ordered: TemporalProperty { .eventually(marks == [1, 2]) }
}
