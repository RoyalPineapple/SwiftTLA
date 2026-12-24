// Written by hand by the DESIGN.md rules from Logger in StuckChoice.swift.
//   dropped slots: never leaves in an output (read only by the `#oneOf` that feeds `slot`)
//   dropped marked: never leaves in an output; StuckChoice.swift:29 `marked = true` removed
//   StuckChoice.swift:28 `if slot { }`: both branches empty, removed
//   StuckChoice.swift:27 `let slot = try #oneOf(slots)`: reads a dropped field, now unused; removed
//   no `#when` removed, so no liveness fallback is recorded
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LoggerStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case tick
    }

    @Action mutating func poke() {
    }

    @Process private static func run() async throws {
        while true {
            try await beat()
        }
    }

    @Step private mutating func beat() throws {
        outputs.tick()
    }
}
