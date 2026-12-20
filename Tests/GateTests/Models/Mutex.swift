// A process family: each worker rests, waits for the lock, and gives it back.
@TLAModel struct Mutex {
    static let workers: Set<Int> = Set(0...1)
    private(set) var holder: Int?

    @Process private static func worker(@In(\Self.workers) id: Int) async throws {
        while true {
            try await rest(id)
            try await acquire(id)
            try await release(id)
        }
    }

    // A worker may rest for ever.
    @Unfair @Step private mutating func rest(_ id: Int) {}

    @Step private mutating func acquire(_ id: Int) -> Progress<Void> {
        guard holder == nil else { return .pending }
        holder = id
        return .completed()
    }

    @Step private mutating func release(_ id: Int) {
        holder = nil
    }

    @Temporal func theLockComesBack(@In(\Self.workers) id: Int) -> TemporalProperty {
        .leadsTo(holder == id, holder != id)
    }
}

// The same workers, asked to take the lock again and again. Resting is not promised to end, so
// one worker may rest for ever: TLC finds that run.
@TLAModel struct MutexIdle {
    static let workers: Set<Int> = Set(0...1)
    private(set) var holder: Int?

    @Process private static func worker(@In(\Self.workers) id: Int) async throws {
        while true {
            try await rest(id)
            try await acquire(id)
            try await release(id)
        }
    }

    @Unfair @Step private mutating func rest(_ id: Int) {}

    @Step private mutating func acquire(_ id: Int) -> Progress<Void> {
        guard holder == nil else { return .pending }
        holder = id
        return .completed()
    }

    @Step private mutating func release(_ id: Int) {
        holder = nil
    }

    @Temporal func eachTakesTheLock(@In(\Self.workers) id: Int) -> TemporalProperty {
        .alwaysEventually(holder == id)
    }
}
