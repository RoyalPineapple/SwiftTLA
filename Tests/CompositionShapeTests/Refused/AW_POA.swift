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
struct M_POA_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    private(set) var innerHeard = false
    private(set) var reply = false
    @Owned private(set) var inner = Bell()
    @Linked var svc: Svc
    @Action mutating func ring() {
        inner.ring()
        rung = true
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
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

@Fair @TLAModel
struct AW_POA {
    @Linked var svc = Svc()
    @Linked var m = M_POA_Q(svc: \Self.$svc)
    private(set) var got = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_POA_Q.Output) {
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
