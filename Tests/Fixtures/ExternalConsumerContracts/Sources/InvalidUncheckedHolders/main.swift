import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct UnrecordedLamp {
    private(set) var on = false
    @Action mutating func toggle() { on = !on }
}

@TLAModel
struct UnrecordedHolder {
    @Owned private(set) var lamp = UnrecordedLamp()
    @Action mutating func press() { lamp.toggle() }
}

@TLAModel
struct UnrecordedCopiesHolder {
    @Owned private(set) var lamps: [MemberID<UnrecordedLamp>: UnrecordedLamp] = [:]
    @Action mutating func add(_ id: MemberID<UnrecordedLamp>) throws {
        try #when(lamps[id] == nil)
        lamps[id] = UnrecordedLamp()
    }
}

// A self-contained leaf can run, but cannot supply the concrete reduction
// required by #check without the checked target.
let _: _ModelReduction<UnrecordedLamp> = ._requireGate(UnrecordedLamp._swiftTLAReduction)

enum Scope {
    @TLAModel
    fileprivate struct Overnight {
        @Owned private(set) var lamp = UnrecordedLamp()
        @Action mutating func press() { lamp.toggle() }
    }
}
