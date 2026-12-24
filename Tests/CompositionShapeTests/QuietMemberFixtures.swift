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
