import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct M_NNN {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
}

@TLAModel
struct M_Ask {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
    @Action mutating func ask() -> Bool { return true }
}

@TLAModel
struct M_Tap {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var tapped = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
    @Action mutating func tap() { tapped = true }
}
