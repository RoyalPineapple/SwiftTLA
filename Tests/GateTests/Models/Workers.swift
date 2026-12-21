// Each worker takes two steps. The two workers can advance independently.
@TLAModel struct Workers {
    static let people: Set<Int> = Set(0...1)
    private(set) var done: Set<Int> = []

    @Process @Fair(.strong) private static func run(@In(\Self.people) id: Int) async throws {
        let ticket = try await issue(id)
        try await finish(ticket)
    }

    @Step private mutating func issue(_ id: Int) -> Int { id }
    @Step private mutating func finish(_ ticket: Int) { done.insert(ticket) }
}

@TLAModel struct Team {
    @Owned private(set) var workers = Workers()
}

@TLAModel struct Teams {
    @Owned private(set) var left = Team()
    @Owned private(set) var right = Team()
    private(set) var started = false

    @Process private static func run() async throws { try await start() }
    @Step private mutating func start() { started = true }
}
