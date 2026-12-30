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

/// The way people use `assert`: it guards the index the next line writes. Under the check, the turn runs on past a
/// false assertion, and the write traps.
@TLAModel
struct GuardedWrite {
    private(set) var slots: [Int] = [0, 0]
    private(set) var index = 0

    @Process private static func run() async throws {
        while true { try await write() }
    }

    @Step private mutating func write() {
        index += 1
        assert(index < slots.count)
        slots[index] = 1
    }
}

/// From the soundness review: a false assert in a plain action, which has no claim of its own.
@TLAModel
struct AssertInAction {
    private(set) var n = 0

    @Action mutating func up() throws {
        try #when(n < 3)
        n += 1
        assert(n < 3)
    }
}

@TLAModel
struct AssertInWholeTurn {
    @Owned private(set) var child = AssertInAction()

    @Action mutating func nudge() throws { try child.up() }

    @Process private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try child.up()
        assert(child.n == 0)
    }
}

@TLAModel
struct HoldsFailingTurn {
    @Owned private(set) var worker = AssertInWholeTurn()
    private(set) var checked = false

    @Action mutating func inspect() { checked = true }
}

@TLAModel
struct ProbedAsserter {
    private(set) var count = 0

    @Action mutating func target() {
        assert(count > 0)
        count += 1
    }

    @Action mutating func inspect() throws {
        try #when(isEnabled(.action(.target)))
        count += 1
    }
}

@TLAModel
struct LinkedFailingTurn {
    @Linked var worker = AssertInWholeTurn()

    @Action mutating func submit() throws { try $worker.send(.nudge) }
}

@TLAModel
struct QueuedAsserter {
    @Linked var receiver = AssertInAction()

    @Action mutating func submit() throws { try $receiver.send(.up) }
}
