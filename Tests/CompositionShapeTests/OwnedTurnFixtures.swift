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
struct DelayedSearch {
    @Outputs enum Output: Hashable, Sendable { case found }
    private(set) var pending = false
    @Action mutating func find() { pending = true }
    @Process private static func run() async throws {
        while true { try await finish() }
    }
    @Step private mutating func finish() throws {
        try #when(pending)
        pending = false
        outputs.found()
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
