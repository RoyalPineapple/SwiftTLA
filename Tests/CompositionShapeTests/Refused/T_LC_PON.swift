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


// process=yes inner=owned Bell heldLink=none
@Fair @TLAModel
struct M_PON {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var innerHeard = false
    @Owned private(set) var inner = Bell()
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
        try await finish()
    }
    @Step private mutating func finish() throws {
        try #when(rung && innerHeard)
        outputs.done()
    }
}

@TLAModel
struct T_LC_PON {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_PON>: M_PON] = [:]
    private(set) var heard: Set<MemberID<M_PON>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_PON>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_PON(), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_PON.Output, from id: MemberID<M_PON>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Reachable var done: Bool { !heard.isEmpty }
    @Eventually var settles: Bool { !heard.isEmpty }
}
