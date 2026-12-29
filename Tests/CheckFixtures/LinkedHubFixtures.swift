import SwiftTLA
import SwiftTLAMacros

/// A light that says when it switches.
@TLAModel
struct HubLight {
    @Outputs enum Output: Hashable, Sendable { case switched(on: Bool) }

    private(set) var on = false

    @Action mutating func toggle() {
        on = !on
        outputs.switched(on: on)
    }
}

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
    private mutating func lightSaid(_ output: HubLight.Output, from id: MemberID<HubLight>) {
        switch output {
        case .switched(let on):
            if on { lit.insert(id) } else { lit.remove(id) }
        }
    }

    @Invariant var noOrphan: Bool { lit.allSatisfy { $lights[$0] != nil } }
}

@TLAModel
struct LinkToHub {
    @Linked var hub = LinkedHub()
    private(set) var paired: Set<MemberID<HubLight>> = []

    @Action mutating func pair(_ id: MemberID<HubLight>) throws {
        try #when(!paired.contains(id))
        try $hub.send(.pair(id: id))
        paired.insert(id)
    }

    @Action mutating func toggle(_ id: MemberID<HubLight>) throws {
        try #when(paired.contains(id))
        try $hub.send(.toggle(id: id))
    }
}

@TLAModel
struct LinkToAbsentHub {
    @Linked var hub = LinkedHub()

    @Action mutating func toggle(_ id: MemberID<HubLight>) throws {
        try $hub.send(.toggle(id: id))
    }
}
