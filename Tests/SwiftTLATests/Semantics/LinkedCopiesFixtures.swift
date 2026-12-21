import SwiftTLA
import SwiftTLAMacros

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
