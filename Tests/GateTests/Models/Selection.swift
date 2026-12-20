// Take one optional value, then require a second. Each copy follows a different path.
@TLAModel struct Selection {
    static let people: Set<Int> = Set(0...2)
    private(set) var seen: [Int: Int] = [:]

    @Process private static func run(@In(\Self.people) id: Int) async throws {
        if let first = try await request(id) {
            guard let second = try await confirm(first) else { return }
            try await record(id, second)
        } else {
            try await skip(id)
        }
    }

    private func request(_ who: Int) async throws -> Int? {
        try await begin(who)
        return try await read(who)
    }

    @Step private mutating func begin(_ id: Int) { seen[id] = 0 }
    @Step private mutating func read(_ id: Int) -> Int? {
        guard id > 0 else { return nil }
        return id
    }
    @Step private mutating func confirm(_ value: Int) -> Progress<Int?> {
        guard value == 2 else { return .completed(nil) }
        return .completed(value + 1)
    }
    @Step private mutating func record(_ id: Int, _ value: Int) { seen[id] = value }
    @Step private mutating func skip(_ id: Int) { seen[id] = -1 }

    @Temporal var eachPath: TemporalProperty { .eventually(seen == [0: -1, 1: 0, 2: 3]) }
}
