import SwiftTLA
import SwiftTLAMacros

/// A member whose one turn writes, then asserts on what it wrote: the assertion holds until the third turn.
@TLAModel
struct CountingAsserter {
    private(set) var count = 0

    @Process private static func run() async throws {
        while true { try await bump() }
    }

    @Step private mutating func bump() throws {
        try #when(count < 4)
        count += 1
        assert(count < 3)
    }
}

/// Its holder, with a part of its own: the member's turn is the holder's turn.
@TLAModel
struct HoldsAsserter {
    @Owned private(set) var asserter = CountingAsserter()
    private(set) var looked = false

    @Action mutating func look() throws {
        try #when(!looked)
        looked = true
    }
}

/// A model alone whose one turn writes, then asserts on what it wrote, and the assertion holds: a run to completion
/// takes the turn on the struct it holds.
@TLAModel
struct SoloTrueAsserter {
    private(set) var log: [Int] = []

    @Process private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        log.append(1)
        assert(log == [1])
    }
}

/// The same, with an assertion that fails.
@TLAModel
struct SoloFalseAsserter {
    private(set) var log: [Int] = []

    @Process private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        log.append(1)
        assert(log.isEmpty)
    }
}
