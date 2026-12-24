@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// A member that counts to three on its own, saying each count.
@TLAModel
struct NestedCounter {
    @Outputs enum Output: Hashable, Sendable { case counted }
    private(set) var count = 0

    @Process private static func run() async throws {
        while try await tally() {}
    }

    @Step private mutating func tally() -> Bool {
        guard count < 3 else { return false }
        count += 1
        outputs.counted()
        return true
    }
}

/// A holder of the counter that passes each count on.
@TLAModel
struct NestedMiddle {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var counter = NestedCounter()
    private(set) var seen = 0
    private(set) var opened = false

    // A model with outputs has an input of its own.
    @Action mutating func open() throws {
        try #when(!opened)
        opened = true
    }

    @Outputs(of: \Self.counter)
    private mutating func counted(_ output: NestedCounter.Output) {
        seen += 1
        outputs.heard()
    }
}

/// A holder of the holder.
@TLAModel
struct NestedTop {
    @Owned private(set) var middle = NestedMiddle()
    private(set) var heard = 0

    @Outputs(of: \Self.middle)
    private mutating func heard(_ output: NestedMiddle.Output) {
        heard += 1
    }

    @Invariant var inStep: Bool { heard == middle.seen && middle.seen == middle.counter.count }
}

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
