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


// process=yes inner=none heldLink=send to Svc
@Fair @TLAModel
struct M_PNS_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        try $svc.send(.ping)
        rung = true
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
    @Process private static func run() async throws {
        try await finish()
    }
    @Step private mutating func finish() throws {
        try #when(rung)
        outputs.done()
    }
}

@Fair @TLAModel
struct AW_PNS {
    @Linked var svc = Svc()
    @Linked var m = M_PNS_Q(svc: \Self.$svc)
    private(set) var got = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_PNS_Q.Output) {
        switch output {
        case .done: break
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: break
        }
    }
    @Reachable var done: Bool { got }
    @Eventually var settles: Bool { got }
}
