import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BypassLamp {
    @Outputs enum Output: Hashable, Sendable { case lit }
    private(set) var on = false
    @Action mutating func turnOn() throws {
        try #when(!on)
        on = true
        outputs.lit()
    }
}

@TLAModel
struct BypassInner {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var lamp = BypassLamp()
    private(set) var pressed = false
    @Action mutating func press() throws {
        try #when(!pressed)
        try lamp.turnOn()
        pressed = true
    }
    @Outputs(of: \Self.lamp) private mutating func lampSaid(_ output: BypassLamp.Output) { outputs.heard() }
}
