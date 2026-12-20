// A procedure: an `async` method made of steps, awaited by the process like one of them.
@TLAModel struct Handshake {
    static let sides: Set<Int> = Set(0...1)
    private(set) var greeted: Set<Int> = []
    private(set) var done: Set<Int> = []

    @Process private static func side(@In(\Self.sides) id: Int) async throws {
        try await greet(id)
        try await finish(id)
    }

    private func greet(_ me: Int) async throws {
        try await wave(me)
        try await waitForOther(me)
    }

    @Step private mutating func wave(_ me: Int) {
        greeted.insert(me)
    }

    @Step private mutating func waitForOther(_ me: Int) -> Progress<Void> {
        guard greeted.count == 2 else { return .pending }
        return .completed()
    }

    @Step private mutating func finish(_ id: Int) {
        done.insert(id)
    }

    @Invariant var doneOnlyAfterBothGreet: Bool { done.isEmpty || greeted.count == 2 }
    @Temporal var bothFinish: TemporalProperty { .eventually(done.count == 2) }
}
