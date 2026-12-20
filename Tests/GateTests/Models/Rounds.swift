// The last step of an iteration moves straight to the next value or out of the loop.
@TLAModel struct Rounds {
    static let rounds = 2
    private(set) var values: [Int] = []

    @Process private static func run() async throws {
        for round in 1...Self.rounds {
            for index in 0..<3 {
                try await append(round, index)
                if try await stop(index) { break }
            }
        }
        for unused in 3..<3 {
            try await unreachable(unused)
        }
    }

    @Step private mutating func append(_ round: Int, _ index: Int) { values.append(round * 10 + index) }
    @Step private mutating func stop(_ index: Int) -> Bool { index == 1 }
    @Step private mutating func unreachable(_ unused: Int) { values.append(unused) }

    @Temporal var ordered: TemporalProperty { .eventually(values == [10, 11, 20, 21]) }
}
