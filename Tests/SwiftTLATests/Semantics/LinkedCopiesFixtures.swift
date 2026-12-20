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

@TLAModel
struct LinkedLamps {
    @Linked(capacity: 2) var lamps: [MemberID<Lamp>: Lamp] = [:]

    @Action mutating func light(_ id: MemberID<Lamp>) throws {
        $lamps.insert(Lamp(), forKey: id)
        try $lamps[id]?.send(.light)
    }

    @Action mutating func replace(_ id: MemberID<Lamp>) {
        $lamps.removeValue(forKey: id)
        $lamps.insert(Lamp(), forKey: id)
    }

    @Reachable var waiting: Bool {
        pendingDeliveries.contains { delivery in
            switch delivery {
            case .sentTo_lamps(let id):
                guard let door = $lamps[id] else { return false }
                return look(door.lit)
            }
        }
    }
}
