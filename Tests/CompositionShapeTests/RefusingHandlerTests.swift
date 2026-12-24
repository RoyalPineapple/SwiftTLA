@testable import SwiftTLA
import SwiftTLAMacros
import Testing

// Cases from the soundness review of the in-place step (project files soundness/review-inplace). A holder's
// `@Outputs(of:)` method that refuses is read by the check as a test before the member's step; in Swift the member writes
// first. Such steps run on the system machine, so the app takes exactly the check's steps.

/// A member whose turn the holder arms, and whose output the holder takes only once it is open.
@TLAModel
struct RefusedTicker {
    @Outputs enum Output: Hashable, Sendable { case tick }
    private(set) var armed = false
    private(set) var n = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        try await tick()
    }

    @Step private mutating func tick() throws {
        try #when(armed)
        n += 1
        outputs.tick()
    }
}

@TLAModel
struct RefusedTickerHolder {
    @Owned private(set) var t = RefusedTicker()
    private(set) var open = false
    private(set) var heard = 0

    @Action mutating func go() throws {
        try t.arm()
    }

    @Action mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.t)
    private mutating func ticked(_ output: RefusedTicker.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant var inSync: Bool { t.n == heard }
}

/// A holder input that calls a member whose output the holder refuses until it is open.
@TLAModel
struct RefusedBell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings < 2)
        rings += 1
        outputs.rang()
    }
}

@TLAModel
struct RefusedBellHolder {
    @Owned private(set) var bell = RefusedBell()
    private(set) var open = false
    private(set) var heard = 0

    @Action mutating func ringIt() throws {
        try bell.ring()
    }

    @Action mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.bell)
    private mutating func rang(_ output: RefusedBell.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant var inSync: Bool { bell.rings == heard }
}

/// A member turn that picks, and a holder that takes only one of the picks.
@TLAModel
struct PickingMember {
    @Outputs enum Output: Hashable, Sendable { case picked(value: Int) }
    private(set) var last = 0

    @Process private static func run() async throws {
        try await pick()
    }

    @Step private mutating func pick() throws {
        let bit = try #oneOf(1...2)
        last = bit
        outputs.picked(value: bit)
    }
}

@TLAModel
struct PickingHolder {
    @Owned private(set) var p = PickingMember()
    private(set) var got = 0

    @Outputs(of: \Self.p)
    private mutating func picked(_ output: PickingMember.Output) throws {
        switch output {
        case .picked(let value):
            try #when(value == 1)
            got = value
        }
    }

    @Invariant var agrees: Bool { got == 0 || got == p.last }
}

/// Recheck case I (R5): `a`'s output method has no `try`, but it calls `b`, whose output method refuses until open. So
/// `a`'s turn writes `a`, then `b`, then is refused.
@TLAModel
struct ChainWorker {
    @Outputs enum Output: Hashable, Sendable { case worked }
    private(set) var armed = false
    private(set) var n = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        try await work()
    }

    @Step private mutating func work() throws {
        try #when(armed)
        n += 1
        outputs.worked()
    }
}

@TLAModel
struct ChainCounter {
    @Outputs enum Output: Hashable, Sendable { case bumped }
    private(set) var m = 0

    @Action mutating func bump() {
        m += 1
        outputs.bumped()
    }
}

@TLAModel
struct ChainHolder {
    @Owned private(set) var a = ChainWorker()
    @Owned private(set) var b = ChainCounter()
    private(set) var open = false
    private(set) var heard = 0

    @Action mutating func go() throws {
        try a.arm()
    }

    @Action mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.a)
    private mutating func aWorked(_ output: ChainWorker.Output) {
        b.bump()
    }

    @Outputs(of: \Self.b)
    private mutating func bBumped(_ output: ChainCounter.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant var inSync: Bool { b.m == heard && a.n == b.m }
}

@Suite("A step whose output a holder refuses runs as the check takes it")
struct RefusingHandlerTests {
    /// Takes turns until none runs, as an actor does, and gives how many ran. More than `limit` is a run that never ends.
    static func settle<Model: _LinkedModel>(_ model: inout Model, limit: Int = 100) -> Int {
        var steps = 0
        while steps <= limit, model._turnList.contains(where: { model._take($0) }) { steps += 1 }
        return steps
    }

    @Test func memberTurnWaitsForTheHolderToTakeItsOutput() {
        var model = RefusedTickerHolder()
        #expect(Self.settle(&model) == 0)
        let armed = model._apply(.go)
        #expect(armed)
        // Closed: the check says the tick is not enabled, so the turn does not run and nothing is half written.
        #expect(Self.settle(&model) == 0)
        #expect(model.t.n == 0 && model.heard == 0)
        let opened = model._apply(.openUp)
        #expect(opened)
        #expect(Self.settle(&model) == 1)
        #expect(model.t.n == 1 && model.heard == 1)
    }

    @Test func valuePathKeepsNoHalfStep() throws {
        var machine = try RefusedTickerHolder.Machine.makeMachine()
        try machine.send(.go)
        try machine.send(.openUp)
        #expect(throws: GeneratedMachineError.self) { try machine.send(.go) }
    }

    @Test func holderInputIsRefusedBeforeTheMemberWrites() {
        var model = RefusedBellHolder()
        let refused = model._apply(.ringIt)
        #expect(!refused)
        #expect(model.bell.rings == 0 && model.heard == 0)
        let opened = model._apply(.openUp)
        #expect(opened)
        let rang = model._apply(.ringIt)
        #expect(rang)
        #expect(model.bell.rings == 1 && model.heard == 1)
    }

    @Test func pickingMemberSettles() {
        var model = PickingHolder()
        #expect(Self.settle(&model) == 1)
        #expect(model.got == 1 && model.p.last == 1)
    }
    @Test func refusalThroughASecondMemberWaitsToo() {
        var model = ChainHolder()
        let armed = model._apply(.go)
        #expect(armed)
        #expect(Self.settle(&model) == 0)
        #expect(model.a.n == 0 && model.b.m == 0 && model.heard == 0)
        let opened = model._apply(.openUp)
        #expect(opened)
        #expect(Self.settle(&model) == 1)
        #expect(model.a.n == 1 && model.b.m == 1 && model.heard == 1)
    }

    @Test func valuePathKeepsNoHalfStepThroughASecondMember() throws {
        var machine = try ChainHolder.Machine.makeMachine()
        try machine.send(.go)
        var model = try machine._systemModel()
        #expect(model.a.n == 0 && model.b.m == 0 && model.heard == 0)
        try machine.send(.openUp)
        model = try machine._systemModel()
        #expect(model.a.n == 1 && model.b.m == 1 && model.heard == 1)
    }
}
