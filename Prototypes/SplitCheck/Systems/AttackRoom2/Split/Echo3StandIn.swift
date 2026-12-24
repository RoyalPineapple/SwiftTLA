// By the rules from Echo3: dropped wake (never leaves; read only by the process step's #when); chirp's #when removed,
// chirp @Unfair (R4). PLANTED generator bug: ping may say hi twice.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Echo3StandIn {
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

    @Process private static func work() async throws {
        while true {
            try await chirp()
        }
    }

    @Unfair @Step private mutating func chirp() throws {
        outputs.hi()
    }
}
