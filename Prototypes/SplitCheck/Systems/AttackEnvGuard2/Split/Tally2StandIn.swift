// By the rules from Tally2: dropped received (no output, no guard of a public action; the claim is the tally's own,
// checked on its side) and pending (read only by the process step's #when). add's body writes only dropped fields:
// removed. answer's #when removed; answer @Unfair (R4).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Tally2StandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack
    }

    @Action mutating func add() {
    }

    @Process private static func work() async throws {
        while true {
            try await answer()
        }
    }

    @Unfair @Step private mutating func answer() throws {
        outputs.ack()
    }
}
