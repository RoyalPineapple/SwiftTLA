import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ZZTrapArg {
    protocol Sink: Sendable { func log(n: Int); func ask(n: Int) -> Bool }
    @Service var sink: any Sink
    private(set) var n = 0
    private(set) var seen = false
    @Action mutating func go() throws {
        try #when(n < 2)
        n += 1
        sink.log(n: 10 / (2 - n))
    }
}

@TLAModel
struct ZZTrapArgReply {
    protocol Sink: Sendable { func log(n: Int); func ask(n: Int) -> Bool }
    @Service var sink: any Sink
    private(set) var n = 0
    private(set) var seen = false
    @Action mutating func go() throws {
        try #when(n < 2)
        n += 1
        if sink.ask(n: 10 / (2 - n)) { seen = true }
    }
}

/// A member whose request argument is its action's parameter.
@TLAModel
struct ZZMemArg {
    protocol Oracle: Sendable { func judge(x: Int) -> Verdict }
    enum Verdict: Hashable, Sendable, CaseIterable { case low, mid, high }
    @Service var oracle: any Oracle
    private(set) var last: Verdict = .low
    private(set) var count = 0
    @Action mutating func ask(@In(0...2) by k: Int) throws {
        try #when(count < 2)
        count += 1
        let v = oracle.judge(x: 6 / (1 - k))
        last = v
    }
}

/// Holder passes its own state into the member's request.
@TLAModel
struct ZZHolderArg {
    @Owned private(set) var m = ZZMemArg()
    private(set) var k = 0
    @Action mutating func go() throws { try m.ask(by: k); k += 1 }
}

/// Second member type with a same-named requirement in its own protocol.
@TLAModel
struct ZZMemB {
    protocol Oracle: Sendable { func judge(x: Int) -> Bool }
    @Service var oracle: any Oracle
    private(set) var yes = 0
    @Action mutating func poke() throws { try #when(yes < 1); if oracle.judge(x: yes) { yes += 1 } }
}

/// Two members, same service type twice, plus a different member with a clashing requirement name.
@TLAModel
struct ZZTwo {
    @Owned private(set) var a = ZZMemArg()
    @Owned private(set) var b = ZZMemArg()
    @Owned private(set) var c = ZZMemB()
    @Action mutating func goA() throws { try a.ask(by: 0) }
    @Action mutating func goB() throws { try b.ask(by: 2) }
    @Action mutating func goC() throws { try c.poke() }
}
