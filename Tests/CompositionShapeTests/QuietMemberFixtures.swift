import SwiftTLA
import SwiftTLAMacros

/// A waiter that first counts, without a word, past a third of the step guard, then waits with a turn that changes
/// nothing: its runs end, and the long quiet stretch must not stop a send.
@TLAModel
struct SlowWaiter {
    private(set) var count = 0
    private(set) var armed = false

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while try await counting() {}
        while true {
            while try await waiting() {}
            try await serve()
        }
    }

    @Step private mutating func counting() -> Bool {
        guard count < 33_000 else { return false }
        count += 1
        return true
    }

    @Step private mutating func waiting() throws -> Bool {
        try #when(armed)
        return true
    }

    @Step private mutating func serve() {
        armed = false
    }
}

/// Its holder arms it, so the long count and the wait are taken in place by the holder's own run.
@TLAModel
struct SlowHost {
    @Owned private(set) var waiter = SlowWaiter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        try waiter.arm()
        pokes = 1
    }
}

/// A shelf that fills itself once at startup: until its process has run, nothing is on it.
@TLAModel
struct StartupShelf {
    private(set) var stock = 0

    @Action mutating func take() throws {
        try #when(stock > 0)
        stock -= 1
    }

    @Process private static func run() async throws {
        while try await filling() {}
    }

    @Step private mutating func filling() -> Bool {
        guard stock < 1 else { return false }
        stock += 1
        return true
    }
}

/// Its holder takes from the shelf, or only opens, which needs nothing from it.
@TLAModel
struct StartupStore {
    @Owned private(set) var shelf = StartupShelf()
    private(set) var open = false

    @Action mutating func take() throws {
        try shelf.take()
    }

    @Action mutating func unlock() throws {
        try #when(!open)
        open = true
    }
}

/// A request may arrive before the owned shelf is stocked. Its guard is
/// false both then and after the last item has been taken.
@TLAModel
struct StartupCustomer {
    @Linked var store = StartupStore()

    @Action mutating func request() throws {
        try $store.send(.take)
    }
}
