import SwiftTLA
import SwiftTLAMacros

// Models that hold copies of a member in a dictionary keyed by `MemberID`. Each count is worked out by hand.

/// A light that says when it switches.
@TLAModel(outputs: HubLightOut.self)
struct HubLight {
    private(set) var on = false

    @Action mutating func toggle() {
        on = !on
        outputs.switched(on: on)
    }
}

@Outputs enum HubLightOut: Hashable, Sendable { case switched(on: Bool) }

/// A hub that pairs lights, switches them and counts the lit ones from what they say.
/// Each id of the pool is unpaired, paired and off, or paired and on, and `lit` follows: 3 states for one id, 9 for two,
/// 27 for three.
@TLAModel
struct Hub {
    @Owned private(set) var lights: [MemberID<HubLight>: HubLight] = [:]
    private(set) var lit = 0

    @Action mutating func pair(_ id: MemberID<HubLight>) throws {
        try #when(lights[id] == nil)
        lights[id] = HubLight()
    }

    @Action mutating func toggle(_ id: MemberID<HubLight>) throws {
        try #when(lights[id] != nil)
        lights[id]?.toggle()
    }

    @Action mutating func unpair(_ id: MemberID<HubLight>) throws {
        try #when(lights[id]?.on == false)
        lights[id] = nil
    }

    @Outputs(of: \Self.lights)
    private mutating func lightSaid(_ output: HubLightOut, from id: MemberID<HubLight>) {
        switch output {
        case .switched(let on): lit += on ? 1 : -1
        }
    }

    @Invariant var litCounted: Bool { lit == lights.values.filter { $0.on }.count }
}
