// Written by hand from Stock in Reserve.swift. The DESIGN.md rules cannot be applied literally here:
//   dropped available: never read in an output, a send or a kept field (a `return` is not in the list), although
//     its value leaves the stock as the answer to `reserve()`
//   Reserve.swift:14 `available = false`: writes only a dropped field, removed
//   Reserve.swift:13 `let accepted = available` and Reserve.swift:15 `return accepted`: no rule covers them, and
//     keeping them does not compile. Here the read is replaced by a free choice, which is what "tests of dropped
//     fields become free choices" would suggest; it is not in the rules.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StockStandIn {
    @Action mutating func reserve() throws -> Bool {
        let accepted = try #oneOf([true, false])  // Reserve.swift:13 available
        return accepted
    }
}
