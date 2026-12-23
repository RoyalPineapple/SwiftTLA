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


// process=yes inner=owned Bell heldLink=send to Svc
@Fair @TLAModel
struct M_POS {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var innerHeard = false
    @Owned private(set) var inner = Bell()
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        inner.ring()
        try $svc.send(.ping)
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
        try await finish()
    }
    @Step private mutating func finish() throws {
        try #when(rung && innerHeard)
        outputs.done()
    }
}

@TLAModel
struct P_WO_O1_POS {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Owned private(set) var m = M_POS(svc: \Self.$svc)
    private(set) var sent = false
    private(set) var heard = false
    private(set) var ponged = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_POS.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: ponged = true
        }
    }
    @Reachable var done: Bool { heard && ponged }
    @Eventually var settles: Bool { heard && ponged }
}

@TLAModel
struct WO_O1_POS {
    @Owned private(set) var p = P_WO_O1_POS()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_O1_POS.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
