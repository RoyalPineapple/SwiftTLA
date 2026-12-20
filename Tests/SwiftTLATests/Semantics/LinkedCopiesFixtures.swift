import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedHub {
    @Linked var lights: [MemberID<HubLight>: HubLight] = [:]
    private(set) var lit: Set<MemberID<HubLight>> = []

    @Action mutating func pair(_ id: MemberID<HubLight>) throws {
        try #when($lights[id] == nil)
        $lights.insert(HubLight(), forKey: id)
    }

    @Action mutating func toggle(_ id: MemberID<HubLight>) throws {
        try #when($lights[id] != nil)
        try $lights[id]?.send(.toggle)
    }

    @Action mutating func unpair(_ id: MemberID<HubLight>) throws {
        try #when($lights[id] != nil)
        $lights.removeValue(forKey: id)
        lit.remove(id)
    }

    @Outputs(of: \Self.$lights)
    private mutating func lightSaid(_ output: HubLightOut, from id: MemberID<HubLight>) {
        switch output {
        case .switched(let on):
            if on { lit.insert(id) } else { lit.remove(id) }
        }
    }

    @Invariant var noOrphan: Bool { lit.allSatisfy { $lights[$0] != nil } }
}
