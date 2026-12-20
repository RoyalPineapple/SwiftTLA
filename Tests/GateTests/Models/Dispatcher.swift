// The queue take and the worker's own step are two different turns.
@TLAModel struct Signal {
    private(set) var ready = false
    private(set) var done = false

    @Action mutating func wake() throws { try #when(!ready); ready = true }
    @Process private static func run() async throws { try await work() }
    @Step private mutating func work() throws { try #when(ready); done = true }
}

@TLAModel struct Dispatcher {
    @Linked var worker = Signal()

    @Process private static func run() async throws { try await start() }
    @Step private mutating func start() throws { try $worker.send(.wake) }
}
