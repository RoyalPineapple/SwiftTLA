import SwiftTLA
import SwiftTLAMacros

/// A lamp that says when it switches.
@TLAModel
struct CopiesLamp {
    @Outputs enum Output: Hashable, Sendable { case switched(on: Bool) }

    private(set) var on = false

    @Action mutating func toggle() {
        on = !on
        outputs.switched(on: on)
    }
}

/// Pairs lamps and counts the lit ones from what they say. Unpairing a lit lamp forgets to count it down.
@TLAModel
struct CopiesRoom {
    @Owned private(set) var lamps: [MemberID<CopiesLamp>: CopiesLamp] = [:]
    private(set) var lit = 0

    @Action mutating func pair(_ id: MemberID<CopiesLamp>) throws {
        try #when(lamps[id] == nil)
        lamps[id] = CopiesLamp()
    }

    @Action mutating func toggle(_ id: MemberID<CopiesLamp>) throws {
        try #when(lamps[id] != nil)
        lamps[id]?.toggle()
    }

    @Action mutating func unpair(_ id: MemberID<CopiesLamp>) throws {
        try #when(lamps[id] != nil)
        lamps[id] = nil
    }

    @Outputs(of: \Self.lamps)
    private mutating func lampSaid(_ output: CopiesLamp.Output, from id: MemberID<CopiesLamp>) {
        switch output {
        case .switched(let on): lit += on ? 1 : -1
        }
    }

    @Invariant var litCounted: Bool { lit == lamps.values.filter { $0.on }.count }
}
