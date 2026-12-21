// Both return sites fill the same binding. Only one runs in each copy.
@TLAModel struct Alternatives {
    static let people = Set(0...1)
    private(set) var totals: [Int: Int] = [:]

    @Process private static func run(@In(\Self.people) id: Int) async throws {
        let amount = try await request(id)
        try await record(id, amount)
    }

    private func request(_ id: Int) async throws -> Int {
        if try await first(id) { return try await small() }
        return try await large()
    }

    @Step private mutating func first(_ id: Int) -> Bool { id == 0 }
    @Step private mutating func small() -> Int { 2 }
    @Step private mutating func large() -> Int { 5 }
    @Step private mutating func record(_ id: Int, _ amount: Int) { totals[id] = amount }

    @Temporal var eachPath: TemporalProperty { .eventually(totals == [0: 2, 1: 5]) }
}
