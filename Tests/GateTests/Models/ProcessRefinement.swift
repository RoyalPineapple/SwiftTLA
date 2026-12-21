// A worker split into two fields still has the same two waiting points.
@TLAModel struct SimpleWorker {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await begin()
        try await finish()
    }
    @Step private mutating func begin() { value = 1 }
    @Step private mutating func finish() { value = 2 }
}

@TLAModel struct DetailedWorker {
    private(set) var first = 0
    private(set) var second = 0

    @Process private static func run() async throws {
        try await begin()
        try await finish()
    }
    @Step private mutating func begin() { first = 1 }
    @Step private mutating func finish() { second = 1 }

    @Refinement var simple: SimpleWorker { SimpleWorker(value: first + second) }
}
