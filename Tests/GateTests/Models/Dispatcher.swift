// The queue take and the worker's own step are two different turns.
@TLAModel struct Signal {
    var ready = false
    var done = false

    @Action mutating func wake() throws { try #when(!ready); ready = true }
    @Process static func run() async throws { try await work() }
    @Step private mutating func work() throws { try #when(ready); done = true }
}

@TLAModel struct Dispatcher {
    @Linked var worker = Signal()

    @Process static func run() async throws { try await start() }
    @Step private mutating func start() throws { try $worker.send(.wake) }
}
