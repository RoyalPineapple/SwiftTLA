@testable import SwiftTLA
import SwiftTLAMacros
import Testing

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
        pokes = 1
        try waiter.arm()
    }
}

/// A holder whose member still has steps to take when the first input arrives. The input waits for them, and a turn
/// that changes nothing is no step, so the runs end.
@Suite("A send waits for a member's startup steps, and a turn that changes nothing ends the run")
struct QuietMemberTests {
    /// Before the fix the send threw "The process is not at this step": the input was refused because the member could
    /// still count, and the run never took those steps first.
    @Test func sendRunsTheMembersStartupFirst() throws {
        var machine = try SlowHost.Machine.makeMachine()
        try machine.send(.poke)
        // The holder took its one poke: a second has nothing to take.
        #expect(throws: GeneratedMachineError.self) { try machine.send(.poke) }
    }

    /// The in-place step stops at the waiting turn, which leaves the waiter where it stood.
    @Test func inPlaceRunEnds() {
        var model = SlowHost()
        var steps = 0
        while model._turnList.contains(where: { model._take($0) }) {
            steps += 1
            if steps > 40_000 { break }
        }
        // 33,000 counts and the turn that ends the count; then the waiter waits, unarmed.
        #expect(steps == 33_001)
        let poked = model._apply(.poke)
        #expect(poked)
        #expect(!model._turnList.contains { model._take($0) })
        #expect(model.waiter.armed)
    }
}
