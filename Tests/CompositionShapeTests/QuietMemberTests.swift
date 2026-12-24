@testable import SwiftTLA
import SwiftTLAMacros
import Testing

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
