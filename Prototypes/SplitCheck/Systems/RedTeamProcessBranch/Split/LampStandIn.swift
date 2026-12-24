// Written by hand by the DESIGN.md rules from Lamp in ProcessBranch.swift.
//   dropped wired: never read in an output, a send or a kept field (a `return` is not in the list)
//   ProcessBranch.swift:33 `wired` (the step's returned value): no rule covers it, and keeping it does not compile.
//     Replaced here by a free choice, which is what "tests of dropped fields become free choices" suggests.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LampStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case lit
        case dark
    }

    @Process private static func run() async throws {
        while true {
            let on = try await look()
            if on {
                try await shine()
            } else {
                try await rest()
            }
        }
    }

    @Step private mutating func look() throws -> Bool {
        let wired = try #oneOf([true, false])  // ProcessBranch.swift:33 wired
        return wired
    }

    @Step private mutating func shine() {
        outputs.lit()
    }

    @Step private mutating func rest() {
        outputs.dark()
    }
}
