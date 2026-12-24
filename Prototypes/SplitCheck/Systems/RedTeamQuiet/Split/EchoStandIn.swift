// Written by hand by the DESIGN.md rules from Echo in Quiet.swift.
//   dropped busy: never leaves in an output; tested at Quiet.swift:30 -> `#when` removed (liveness fallback for settle)
//   removed Quiet.swift:31 `busy = false` (writes only a dropped field)
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct EchoStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case pong
    }

    @Action mutating func ping() {
        outputs.pong()
    }

    @Process private static func work() async throws {
        while true {
            try await settle()
        }
    }

    @Step private mutating func settle() throws {
        // Quiet.swift:30 try #when(busy) -- removed
    }
}
