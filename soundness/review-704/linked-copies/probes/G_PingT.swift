import SwiftTLA
import SwiftTLAMacros

/// Each `done` from a copy sends it another ring from the handler: the copy waits for room in its outbox while the
/// holder's handler waits for room in the copy's inbox.
@TLAModel
struct G_PingT {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNN(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $ms[id]?.send(.ring)
        }
    }
}
