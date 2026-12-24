// Written by hand by the DESIGN.md rules from Logger in Nested.swift.
//   dropped spinner: a linked member with no outputs (no handler writes a kept field); Nested.swift:38
//     `try $spinner.send(.log)` removed
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LoggerStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case tick
    }

    @Action mutating func note() throws {
        outputs.tick()
    }
}
