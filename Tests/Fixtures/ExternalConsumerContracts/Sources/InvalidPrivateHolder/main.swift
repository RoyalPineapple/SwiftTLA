import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PublicLamp {
    private(set) var on = false
    @Action mutating func toggle() { on = !on }
}

// A fileprivate model is read only in its own file, so no read, the macro's or the plugin's, can check its members.
enum Scope {
    @TLAModel
    fileprivate struct Overnight {
        @Owned private(set) var lamp = PublicLamp()
        @Action mutating func press() { lamp.toggle() }
    }
}
