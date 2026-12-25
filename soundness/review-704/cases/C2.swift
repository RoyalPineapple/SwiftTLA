import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Ticker2 {
    @Outputs enum Output: Hashable, Sendable { case tick }
    private(set) var t = 0
    @Process private static func run() async throws { while try await step() {} }
    @Step private mutating func step() -> Bool {
        if t == 2 { return false }
        t += 1
        outputs.tick()
        return true
    }
    @Action mutating func reset() throws {
        try #when(t == 1)
        t = 0
    }
}

/// `set` writes, then calls a member action that refuses once the member's turns have run.
@TLAModel
struct Clock2 {
    @Owned private(set) var k = Ticker2()
    private(set) var ticks = 0
    private(set) var sets = 0
    @Action mutating func set() throws {
        sets += 1
        try k.reset()
    }
    @Invariant var neverSet: Bool { sets == 0 }
    @Outputs(of: \Self.k)
    private mutating func kSaid(_ o: Ticker2.Output) {
        switch o {
        case .tick: ticks += 1
        }
    }
}

@main struct Main { static func main() throws { var m = try Clock2.Machine.makeMachine(); do { try m.send(.set) } catch { print("threw", error) }; let s = try m._systemModel(); print("t", s.k.t, "sets", s.sets) } }
