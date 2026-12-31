import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PanelLamp {
    private(set) var on = false

    @Action mutating func toggle() { on = !on }
}

@TLAModel
struct OwnedPanel {
    @Owned private(set) var lamp = PanelLamp()
    @Action mutating func press() { lamp.toggle() }

    @Constraint var admitted: Bool { !lamp.on }
    @Invariant var off: Bool { !lamp.on }
}

/// The projected body of press is empty because it also calls the lamp.
/// Its guard asks about a local input, independently of any claim or process.
@TLAModel
struct GuardedPanel {
    @TLAModel
    struct Lamp {
        private(set) var on = false

        @Action mutating func toggle() { on = !on }
    }

    @Owned private(set) var lamp = Lamp()  // Supplied by the owner at startup.
    private(set) var locked = false  // The press query must see this original value.

    @Action mutating func lock() throws {
        try #when(!locked)
        locked = true
    }

    @Action mutating func press() throws {
        try #when(isEnabled(.action(.lock)))
        lamp.toggle()
    }
}

@TLAModel
struct UnconstrainedPanel {
    @Owned private(set) var lamp = PanelLamp()
    @Action mutating func press() { lamp.toggle() }

    @Invariant var off: Bool { !lamp.on }
}

@TLAModel
struct BoundedLamp {
    private(set) var on = false

    @Action mutating func toggle() { on = !on }
    @TLAName("Admitted") @Constraint var admitted: Bool { !on }
}

/// Both filters share their spelling. They reject different physical arrivals.
@TLAModel
struct FilteredPanel {
    @Owned private(set) var lamp = BoundedLamp()
    private(set) var locked = false

    @Action mutating func press() { lamp.toggle() }
    @Action mutating func lock() { locked = true }
    @TLAName("Admitted") @Constraint var admitted: Bool { !locked }
}

@TLAModel
struct FieldFilteredPanel {
    @Owned private(set) var lamp = PanelLamp()
    @Owned private(set) var other = MoveReadinessProbe()

    @Action mutating func press() { lamp.toggle() }
    @Constraint var admitted: Bool {
        let dark = !lamp.on
        return dark
    }
}

/// No action or process body reads isEnabled. Only this state filter needs the owner's action context.
@TLAModel
struct QueryFilteredPanel {
    @Owned private(set) var lamp = PanelLamp()

    @Action mutating func press() throws {
        try #when(!lamp.on)
        lamp.toggle()
    }

    @Constraint var admitted: Bool {
        let ready = isEnabled(.action(.press))
        return ready
    }
}

@TLAModel
struct GetterFilteredPanel {
    @Owned private(set) var lamp = PanelLamp()
    @Owned private(set) var other = MoveReadinessProbe()

    @Action mutating func press() throws {
        try #when(!lamp.on)
        lamp.toggle()
    }

    @Constraint var admitted: Bool { canPress }
    private var canPress: Bool { isEnabled(.action(.press)) }
}

@TLAModel
struct FilteredBank {
    @Owned private(set) var lamps: [MemberID<BoundedLamp>: BoundedLamp] = [:]

    @Action mutating func add(_ id: MemberID<BoundedLamp>) throws {
        try #when(lamps[id] == nil)
        lamps[id] = BoundedLamp()
    }

    @Action mutating func remove(_ id: MemberID<BoundedLamp>) throws {
        try #when(lamps[id] != nil)
        lamps[id] = nil
    }

    @Action mutating func toggle(_ id: MemberID<BoundedLamp>) throws {
        try #when(lamps[id] != nil)
        lamps[id]?.toggle()
    }
}

@TLAModel
struct QueryTrackedPanel {
    @Owned private(set) var lamp = PanelLamp()

    @Action mutating func press() throws {
        try #when(!lamp.on)
        lamp.toggle()
    }

    @Invariant var tracksPress: Bool { isEnabled(.action(.press)) == !lamp.on }
}
