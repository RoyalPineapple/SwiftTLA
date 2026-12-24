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


// process=no inner=none heldLink=send to Svc
@TLAModel
struct M_NNS_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        try $svc.send(.ping)
        rung = true
        outputs.done()
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}

@Fair @TLAModel
struct AW_NNS {
    @Linked var svc = Svc()
    @Linked var m = M_NNS_Q(svc: \Self.$svc)
    private(set) var got = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNS_Q.Output) {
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
