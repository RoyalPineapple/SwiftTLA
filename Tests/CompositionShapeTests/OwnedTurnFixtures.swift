import SwiftTLA
import SwiftTLAMacros

/// The first turn changes only the member. Every later turn succeeds without changing anything.
@TLAModel
struct OS_Once {
    @Owned private(set) var lamp = OS_OwnLamp()
    @Process private static func run() async throws {
        while true { try await light() }
    }
    @Step private mutating func light() {
        if !lamp.on { lamp.toggle() }
    }
}

@TLAModel
struct SearchDriver {
    @Outputs enum Output: Hashable, Sendable { case done }
    @Owned private(set) var search = DelayedSearch()
    private(set) var again = true
    @Action mutating func start() { search.find() }
    @Outputs(of: \Self.search)
    private mutating func found(_ output: DelayedSearch.Output) {
        switch output {
        case .found:
            if again {
                again = false
                search.find()
            } else {
                outputs.done()
            }
        }
    }
}

@TLAModel
struct ShelfSignal {
    @Outputs enum Output: Hashable, Sendable { case lit }
    @Owned private(set) var shelf = LampShelf()
    private(set) var listening = false

    @Action mutating func listen() { listening = true }

    @Process private static func run() async throws {
        while true { try await light() }
    }

    @Step private mutating func light() {
        if !shelf.lamp.on { shelf.flip() }
        if listening { outputs.lit() }
    }
}

/// One return is addressed to the root process while another physical site
/// can hold requests. Use the generated caller's address and saved site.
@TLAModel
struct WaitingWithRoom {
    @Owned private(set) var search = DelayedSearch()
    @Linked var svc = Svc()
    private(set) var settled = false
    private(set) var returned = false

    @Action mutating func makeRoom() { search.find() }

    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }

    @Step private mutating func finish(_ answer: Bool) { returned = answer }

    @Outputs(of: \Self.search)
    private mutating func clear(_ output: DelayedSearch.Output) {
        switch output {
        case .found: settled = true
        }
    }

    @Outputs(of: \Self.$svc)
    private mutating func receive(_ output: Svc.Output) {
        switch output {
        case .pong: break
        }
    }
}
