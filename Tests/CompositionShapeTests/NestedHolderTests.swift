@testable import SwiftTLA
import SwiftTLAMacros
import Testing

@Suite("A holder held by another holder takes its turns in place")
struct NestedHolderTests {
    @Test func heldHolderRunsInPlace() {
        var middle = NestedMiddle()
        // The holder's own numbering of its member's turn: in place, so it answers rather than nil.
        let ran = NestedMiddle._SwiftTLASystem._authoredTurn(1, on: &middle)
        #expect(ran == true)
        #expect(middle.seen == 1 && middle.counter.count == 1)
    }

    @Test func topSettlesWithEveryOutputPassedUp() {
        var model = NestedTop()
        var steps = 0
        while steps <= 10, model._turnList.contains(where: { model._take($0) }) { steps += 1 }
        // Three counts, then the turn that ends the counter's loop.
        #expect(steps == 4)
        #expect(model.heard == 3 && model.middle.seen == 3 && model.middle.counter.count == 3)
    }
}
