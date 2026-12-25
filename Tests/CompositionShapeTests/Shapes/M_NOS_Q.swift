import SwiftTLA
import SwiftTLAMacros

// process=no inner=owned Bell heldLink=send to Svc
@TLAModel
struct M_NOS_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    private(set) var innerHeard = false
    @Owned private(set) var inner = Bell()
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        inner.ring()
        try $svc.send(.ping)
        rung = true
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
    @Outputs(of: \Self.inner)
    private mutating func innerSaid(_ output: Bell.Output) {
        switch output {
        case .rang:
            innerHeard = true
            outputs.done()
        }
    }
}
