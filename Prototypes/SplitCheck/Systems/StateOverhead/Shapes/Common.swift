import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Bell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rang = false
    @Action mutating func ring() {
        rang = true
        outputs.rang()
    }
}

@TLAModel
struct Svc {
    @Outputs enum Output: Hashable, Sendable { case pong }
    private(set) var pinged = false
    private(set) var asked = false
    @Action mutating func ping() {
        pinged = true
        outputs.pong()
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}
