import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedLamps {
    @Linked(capacity: 2) var lamps: [MemberID<Lamp>: Lamp] = [:]

    @Action mutating func light(_ id: MemberID<Lamp>) throws {
        // Inserting a live copy keeps its queue. Only a fresh copy is known to have room.
        if $lamps[id] == nil {
            try #when($lamps[id] == nil)
            $lamps.insert(Lamp(), forKey: id)
            try $lamps[id]?.send(.light)
        } else {
            try $lamps[id]?.send(.light)
        }
    }

    @Action mutating func replace(_ id: MemberID<Lamp>) {
        $lamps.removeValue(forKey: id)
        $lamps.insert(Lamp(), forKey: id)
    }

    @Reachable var waiting: Bool {
        pendingDeliveries.contains { delivery in
            switch delivery {
            case .sentTo_lamps(let id): return $lamps[id] != nil
            }
        }
    }
}

@TLAModel
struct PairedLamps {
    @Linked(capacity: 2) var lamps: [MemberID<Lamp>: Lamp] = [:]

    @Action mutating func pair(_ id: MemberID<Lamp>) throws {
        try #when($lamps[id] == nil)
        $lamps.insert(Lamp(), forKey: id)
        try $lamps[id]?.send(.light)
    }

    @Refinement(behavior: .initialAndNext)
    var lighting: LinkedLamps { LinkedLamps(lamps: $lamps) }
}

@TLAModel
struct MailboxReplacement {
    @Linked(capacity: 1) var desks: [MemberID<MailRecipient>: MailRecipient] = [:]

    @Action mutating func open(_ id: MemberID<MailRecipient>) throws {
        try #when($desks[id] == nil)
        $desks.insert(MailRecipient(), forKey: id)
    }

    @Action mutating func postAndClose(_ id: MemberID<MailRecipient>) throws {
        try #when($desks[id] != nil)
        try $desks[id]?.send(.record(value: 1))
        $desks.removeValue(forKey: id)
    }

    @Action mutating func postAndReopen(_ id: MemberID<MailRecipient>) throws {
        try #when($desks[id] != nil)
        try $desks[id]?.send(.record(value: 1))
        $desks.removeValue(forKey: id)
        $desks.insert(MailRecipient(), forKey: id)
        try $desks[id]?.send(.record(value: 2))
    }
}
