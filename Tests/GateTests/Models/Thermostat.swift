// Helpers: computed properties and functions that give a value and change nothing.
@TLAModel struct Thermostat {
    enum Mode: CaseIterable { case off, heat, cool }

    static let low = 18
    static let high = 22

    private(set) var room = 20
    private(set) var mode = Mode.off
    private(set) var changes = 0

    var tooCold: Bool { room < Self.low }
    var tooWarm: Bool { room > Self.high }
    var wanted: Mode { tooCold ? .heat : (tooWarm ? .cool : .off) }

    private func after(_ drift: Int) -> Int { room + drift }
    private static func within(_ value: Int, of limit: Int) -> Bool { value >= -limit && value <= limit }
    private func share(of total: Int) -> Int { total / changes }

    @Action mutating func drift(@In(-1...1) by: Int) throws {
        try #when(Self.within(after(by) - 20, of: 4))
        room = after(by)
        // `wanted` reads the room as it is now, after the assignment above.
        if mode != wanted {
            mode = wanted
            if changes < 3 { changes += 1 }
        }
    }

    @Invariant var modeFollowsTheRoom: Bool { mode == wanted }
    @Invariant var changesAreCounted: Bool { changes == 0 || share(of: changes) == 1 }
}

// `share` divides by a count that starts at zero, and nothing guards the call.
@TLAModel struct ThermostatUnguarded {
    private(set) var changes = 0

    private func share(of total: Int) -> Int { total / changes }

    @Action mutating func bump() throws {
        try #when(changes < 2)
        changes += 1
    }

    @Invariant var shareIsOne: Bool { share(of: changes) == 1 }
}
