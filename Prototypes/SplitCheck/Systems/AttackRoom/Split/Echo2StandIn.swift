// PLANTED generator bug: ping may say hi twice. Alone, it still has the one-hi step the member takes, so P1 passes.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Echo2StandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case hi
    }

    @Action mutating func ping() throws {
        let twice = try #oneOf([false, true])
        outputs.hi()
        if twice {
            outputs.hi()
        }
    }
}
