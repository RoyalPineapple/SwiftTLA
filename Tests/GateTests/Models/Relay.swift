// Values a process keeps between steps: `while let` for each message in turn, `let` for one.
@TLAModel struct Relay {
    static let messages = [3, 1, 2]
    private(set) var sent = 0
    private(set) var received: [Int] = []
    private(set) var reported: Int?

    @Process private static func run() async throws {
        while let message = try await next() {
            try await deliver(message)
        }
        let total = try await count()
        try await report(total)
    }

    @Step private mutating func next() -> Int? {
        guard sent < Self.messages.count else { return nil }
        sent += 1
        return Self.messages[sent - 1]
    }

    @Step private mutating func deliver(_ message: Int) {
        received.append(message)
    }

    @Step private mutating func count() -> Int { received.count }

    @Step private mutating func report(_ total: Int) {
        reported = total
    }

    @Invariant var deliveredInOrder: Bool { received.count <= sent }
    @Temporal var reportsEverything: TemporalProperty { .eventually(reported == Self.messages.count) }
}

// A family keeps a value for each member: each person takes a ticket and then uses it.
@TLAModel struct Tickets {
    static let people: Set<Int> = Set(0...1)
    private(set) var issued = 0
    private(set) var used: [Int: Int] = [:]

    @Process private static func person(@In(\Self.people) id: Int) async throws {
        let ticket = try await take(id)
        try await use(id, ticket)
    }

    @Step private mutating func take(_ id: Int) -> Int {
        issued += 1
        return issued
    }

    @Step private mutating func use(_ id: Int, _ ticket: Int) {
        used[id] = ticket
    }

    @Invariant var ticketsAreIssued: Bool { used.values.allSatisfy { $0 >= 1 && $0 <= issued } }
}
