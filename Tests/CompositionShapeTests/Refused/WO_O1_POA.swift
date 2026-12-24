import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Bell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rang = false
    @Action mutating func ring() {
        rang = true
        outputs.rang()
    }
}

@TLAModel
struct Svc {
    @Outputs enum Output: Hashable, Sendable { case pong }
    private(set) var pinged = false
    private(set) var asked = false
    @Action mutating func ping() {
        pinged = true
        outputs.pong()
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}


// process=yes inner=owned Bell heldLink=await Svc from process
@Fair @TLAModel
struct M_POA {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var innerHeard = false
    private(set) var reply = false
    @Owned private(set) var inner = Bell()
    @Linked var svc: Svc
    @Action mutating func ring() {
        inner.ring()
        rung = true
    }
    @Outputs(of: \Self.inner)
    private mutating func innerSaid(_ output: Bell.Output) {
        switch output {
        case .rang:
            innerHeard = true
        }
    }
    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }
    @Step private mutating func finish(_ answer: Bool) throws {
        try #when(rung && innerHeard)
        reply = answer
        outputs.done()
    }
}

@TLAModel
struct P_WO_O1_POA {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Owned private(set) var m = M_POA(svc: \Self.$svc)
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_POA.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: break
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}

@TLAModel
struct WO_O1_POA {
    @Owned private(set) var p = P_WO_O1_POA()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_O1_POA.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
